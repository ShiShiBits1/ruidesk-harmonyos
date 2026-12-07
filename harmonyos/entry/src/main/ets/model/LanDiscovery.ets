import { socket } from '@kit.NetworkKit';
import { util } from '@kit.ArkTS';

const DISCOVERY_PORT = 21119;
const DISCOVERY_TIME_MS = 2400;
const MAX_PACKET = 2048;

export class LanPeer {
  id: string = '';
  name: string = '';
  address: string = '';
}

// RendezvousMessage.peer_discovery (field 22) containing PeerDiscovery.cmd = "ping".
const DISCOVERY_PING = [0xB2, 0x01, 0x06, 0x0A, 0x04, 0x70, 0x69, 0x6E, 0x67];

class DiscoveryPacket {
  private offset: number = 0;
  private readonly bytes: Uint8Array;

  constructor(bytes: Uint8Array) {
    this.bytes = bytes;
  }

  fields(): Map<number, Uint8Array> {
    const fields = new Map<number, Uint8Array>();
    while (this.offset < this.bytes.length) {
      const key = this.varint();
      if ((key & 7) !== 2 || key < 8) {
        return new Map<number, Uint8Array>();
      }
      const size = this.varint();
      const end = this.offset + size;
      if (size < 0 || end > this.bytes.length) {
        return new Map<number, Uint8Array>();
      }
      fields.set(key >>> 3, this.bytes.subarray(this.offset, end));
      this.offset = end;
    }
    return fields;
  }

  private varint(): number {
    let value = 0;
    for (let shift = 0; shift <= 21 && this.offset < this.bytes.length; shift += 7) {
      const byte = this.bytes[this.offset++];
      value |= (byte & 127) << shift;
      if (byte < 128) {
        return value;
      }
    }
    return -1;
  }
}

export function readDiscoveryReply(message: ArrayBuffer, address: string): LanPeer | undefined {
  if (message.byteLength > MAX_PACKET || !/^(\d{1,3}\.){3}\d{1,3}$/.test(address)) {
    return undefined;
  }
  const discovery = new DiscoveryPacket(new Uint8Array(message)).fields().get(22);
  if (discovery === undefined) {
    return undefined;
  }
  const fields = new DiscoveryPacket(discovery).fields();
  const command = fields.get(1);
  const id = fields.get(3);
  const name = fields.get(5);
  const decoder = util.TextDecoder.create('utf-8');
  if (!command || !id || decoder.decodeToString(command) !== 'pong') {
    return undefined;
  }
  const peer = new LanPeer();
  peer.id = decoder.decodeToString(id);
  if (!/^[a-zA-Z0-9_-]{1,48}$/.test(peer.id)) {
    return undefined;
  }
  peer.name = name ? decoder.decodeToString(name).slice(0, 80) : '';
  peer.address = address;
  return peer;
}

export async function discoverLanPeers(): Promise<LanPeer[]> {
  const peers = new Map<string, LanPeer>();
  const udp = socket.constructUDPSocketInstance();
  udp.on('message', (event: socket.SocketMessageInfo) => {
    const peer = readDiscoveryReply(event.message, event.remoteInfo.address);
    if (peer && peers.size < 128) {
      peers.set(peer.id, peer);
    }
  });
  try {
    await udp.bind({ address: '0.0.0.0', family: 1, port: 0 });
    await udp.setExtraOptions({ broadcast: true });
    await udp.send({ data: new Uint8Array(DISCOVERY_PING).buffer,
      address: { address: '255.255.255.255', family: 1, port: DISCOVERY_PORT } });
    await new Promise<void>((resolve: () => void) => { setTimeout(resolve, DISCOVERY_TIME_MS); });
    return Array.from(peers.values());
  } finally {
    udp.off('message');
    await udp.close();
  }
}
