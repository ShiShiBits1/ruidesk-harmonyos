import { url, util } from '@kit.ArkTS';
import { connection, socket, webSocket } from '@kit.NetworkKit';
import { ffiGetOption } from '../ohos_ffi';

const DEFAULT_SERVER = 'rs-ny.rustdesk.com';
const DEFAULT_RENDEZVOUS_PORT = 21116;
const TIMEOUT_MS = 5000;
const MAX_FRAME_BYTES = 65536;
const ONLINE_REQUEST_FIELD = 23;
const ONLINE_RESPONSE_FIELD = 24;
export const MAX_STATUS_PEERS = 64;

export class StatusEndpoint {
  host: string = '';
  port: number = 0;
  wsUrl: string = '';
}

export function queryableDeviceId(id: string): boolean {
  return /^[a-zA-Z0-9_-]{1,64}$/.test(id);
}

export function resolveStatusEndpoint(server: string, useWebSocket: boolean, apiServer: string,
  webSocketPort: string): StatusEndpoint | undefined {
  const custom = server.trim();
  let address = custom || DEFAULT_SERVER;
  if (!address.startsWith('[') && address.split(':').length > 2) {
    address = '[' + address + ']';
  }
  try {
    const parsed = url.URL.parseURL('http://' + address);
    if (!parsed.hostname || parsed.username || parsed.password || parsed.pathname !== '/' || parsed.search || parsed.hash) {
      return undefined;
    }
    const configuredPort = /:(\d+)$/.exec(address);
    const port = configuredPort ? Number(configuredPort[1]) : DEFAULT_RENDEZVOUS_PORT;
    if (!Number.isInteger(port) || port < 2 || port > 65535) {
      return undefined;
    }
    const endpoint = new StatusEndpoint();
    endpoint.host = parsed.hostname.replace(/^\[|\]$/g, '');
    // RustDesk sends OnlineRequest to the NAT test TCP listener (ID port - 1).
    endpoint.port = port - 1;
    if (useWebSocket) {
      const numericHost = endpoint.host.includes(':') || /^\d+\.\d+\.\d+\.\d+$/.test(endpoint.host);
      if (numericHost) {
        if (port > 65533) {
          return undefined;
        }
        endpoint.wsUrl = 'ws://' + parsed.hostname + ':' + (port + 2);
      } else {
        const wsPort = Number(webSocketPort);
        const portSuffix = custom && Number.isInteger(wsPort) && wsPort > 0 && wsPort <= 65535
          ? ':' + wsPort : '';
        endpoint.wsUrl = (apiServer.startsWith('https:') ? 'wss://' : 'ws://') +
          parsed.hostname + portSuffix + '/ws/id';
      }
    }
    return endpoint;
  } catch (_) {
    return undefined;
  }
}

export function configuredStatusEndpoint(): StatusEndpoint | undefined {
  return resolveStatusEndpoint(ffiGetOption('custom-rendezvous-server'), ffiGetOption('allow-websocket') === 'Y',
    ffiGetOption('api-server'), ffiGetOption('websocket-port'));
}

function writeVarint(output: number[], value: number): void {
  while (value > 0x7f) {
    output.push((value & 0x7f) | 0x80);
    value >>>= 7;
  }
  output.push(value);
}

function writeBytes(output: number[], field: number, bytes: Uint8Array): void {
  writeVarint(output, field * 8 + 2);
  writeVarint(output, bytes.length);
  for (const value of bytes) {
    output.push(value);
  }
}

export function onlineRequest(clientId: string, peerIds: string[]): Uint8Array {
  const encoder = new util.TextEncoder();
  const request: number[] = [];
  if (clientId) {
    writeBytes(request, 1, encoder.encodeInto(clientId));
  }
  for (const id of peerIds) {
    writeBytes(request, 2, encoder.encodeInto(id));
  }
  const message: number[] = [];
  writeBytes(message, ONLINE_REQUEST_FIELD, new Uint8Array(request));
  return new Uint8Array(message);
}

class ProtoReader {
  private bytes: Uint8Array;
  private offset: number = 0;

  constructor(bytes: Uint8Array) {
    this.bytes = bytes;
  }

  private varint(): number {
    let value = 0;
    for (let shift = 0; shift <= 49 && this.offset < this.bytes.length; shift += 7) {
      const next = this.bytes[this.offset++];
      value += (next & 0x7f) * Math.pow(2, shift);
      if ((next & 0x80) === 0) {
        return value;
      }
    }
    throw new Error('Invalid protobuf integer');
  }

  private take(count: number): Uint8Array {
    if (count > this.bytes.length - this.offset) {
      throw new Error('Truncated protobuf field');
    }
    const start = this.offset;
    this.offset += count;
    return this.bytes.subarray(start, this.offset);
  }

  field(number: number): Uint8Array | undefined {
    while (this.offset < this.bytes.length) {
      const tag = this.varint();
      const wireType = tag % 8;
      switch (wireType) {
        case 0:
          this.varint();
          break;
        case 1:
          this.take(8);
          break;
        case 2: {
          const value = this.take(this.varint());
          if (Math.floor(tag / 8) === number) {
            return value;
          }
          break;
        }
        case 5:
          this.take(4);
          break;
        default:
          throw new Error('Invalid protobuf field type');
      }
    }
    return undefined;
  }
}

export function onlineResponse(message: Uint8Array): Uint8Array | undefined {
  const response = new ProtoReader(message).field(ONLINE_RESPONSE_FIELD);
  return response ? new ProtoReader(response).field(1) ?? new Uint8Array(0) : undefined;
}

export function frameMessage(message: Uint8Array): ArrayBuffer {
  const headerSize = message.length <= 0x3f ? 1 : (message.length <= 0x3fff ? 2 : 3);
  const packet = new Uint8Array(headerSize + message.length);
  const header = message.length * 4 + headerSize - 1;
  for (let i = 0; i < headerSize; i++) {
    packet[i] = (header >>> (i * 8)) & 0xff;
  }
  packet.set(message, headerSize);
  return packet.buffer;
}

export class StatusFrameReader {
  private pending: Uint8Array = new Uint8Array(0);

  append(chunk: ArrayBuffer): Uint8Array[] {
    if (chunk.byteLength + this.pending.length > MAX_FRAME_BYTES + 4) {
      throw new Error('Online response too large');
    }
    const data = new Uint8Array(this.pending.length + chunk.byteLength);
    data.set(this.pending);
    data.set(new Uint8Array(chunk), this.pending.length);
    const frames: Uint8Array[] = [];
    let offset = 0;
    while (offset < data.length) {
      const headerSize = (data[offset] & 3) + 1;
      if (data.length - offset < headerSize) {
        break;
      }
      let header = 0;
      for (let i = 0; i < headerSize; i++) {
        header += data[offset + i] * Math.pow(256, i);
      }
      const size = Math.floor(header / 4);
      if (size > MAX_FRAME_BYTES) {
        throw new Error('Invalid online response size');
      }
      const start = offset + headerSize;
      if (data.length - start < size) {
        break;
      }
      frames.push(data.subarray(start, start + size));
      offset = start + size;
    }
    this.pending = data.slice(offset);
    return frames;
  }
}

export class RendezvousProbe {
  private cancelRequest: (() => void) | undefined = undefined;

  cancel(): void {
    this.cancelRequest?.();
  }

  query(endpoint: StatusEndpoint, clientId: string, ids: string[]): Promise<Map<string, boolean> | undefined> {
    const message = onlineRequest(clientId, ids);
    return new Promise<Map<string, boolean> | undefined>((resolve) => {
      let done = false;
      let disconnect: () => void = () => {};
      const finish = (states?: Uint8Array): void => {
        if (done) {
          return;
        }
        done = true;
        clearTimeout(timeout);
        this.cancelRequest = undefined;
        try {
          disconnect();
        } catch (_) {
          // A peer-initiated close can already have released the socket.
        }
        if (!states || states.length < Math.ceil(ids.length / 8)) {
          resolve(undefined);
          return;
        }
        const results = new Map<string, boolean>();
        ids.forEach((id: string, i: number) => {
          results.set(id, (states[Math.floor(i / 8)] & (0x80 >>> (i % 8))) !== 0);
        });
        resolve(results);
      };
      const timeout = setTimeout(() => { finish(); }, TIMEOUT_MS);
      this.cancelRequest = () => { finish(); };
      const receive = (packet: Uint8Array): void => {
        try {
          const states = onlineResponse(packet);
          if (states) {
            finish(states);
          }
        } catch (_) {
          finish();
        }
      };

      try {
        if (endpoint.wsUrl) {
          const client = webSocket.createWebSocket();
          disconnect = () => { client.close().catch(() => {}); };
          client.on('message', (error, data) => {
            if (error || typeof data === 'string' || data.byteLength > MAX_FRAME_BYTES) {
              finish();
              return;
            }
            receive(new Uint8Array(data));
          });
          client.on('close', () => { finish(); });
          client.on('error', () => { finish(); });
          client.connect(endpoint.wsUrl).then((connected: boolean): void => {
            if (!connected) {
              finish();
            } else if (!done) {
              client.send(message.buffer).catch(() => { finish(); });
            }
          }).catch(() => { finish(); });
        } else {
          const client = socket.constructTCPSocketInstance();
          disconnect = () => { client.close().catch(() => {}); };
          const reader = new StatusFrameReader();
          client.on('error', () => { finish(); });
          client.on('close', () => { finish(); });
          client.on('message', (event: socket.SocketMessageInfo) => {
            try {
              for (const packet of reader.append(event.message)) {
                receive(packet);
              }
            } catch (_) {
              finish();
            }
          });
          connection.getAddressesByName(endpoint.host).then(async (addresses: connection.NetAddress[]) => {
            const resolved = addresses.find((address: connection.NetAddress): boolean => address.family === 1) ??
              addresses[0];
            if (done || !resolved) {
              finish();
              return;
            }
            const family = resolved.family ?? (resolved.address.includes(':') ? 2 : 1);
            await client.connect({ address: { address: resolved.address, family, port: endpoint.port },
              timeout: TIMEOUT_MS });
            if (!done) {
              await client.send({ data: frameMessage(message) });
            }
          }).catch(() => { finish(); });
        }
      } catch (_) {
        finish();
      }
    });
  }
}
