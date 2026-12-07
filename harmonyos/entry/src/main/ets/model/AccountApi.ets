import { deviceInfo } from '@kit.BasicServicesKit';
import { http } from '@kit.NetworkKit';
import { url, util } from '@kit.ArkTS';
import { ffiGetOption, ffiGetServerId, ffiSetOption } from '../ohos_ffi';
import { parseJsonObject } from './Utils';

const DEVICE_UUID_OPTION = 'desklink-account-device-uuid';
const DEFAULT_ACCOUNT_API = 'https://admin.rustdesk.com';
const DEFAULT_ID_PORT = 21116;

export class AccountIdentity {
  id: string = '';
  uuid: string = '';
}

class AccountDeviceInfo {
  os: string = 'harmonyos';
  type: string = 'client';
  name: string = deviceInfo.productModel || 'HarmonyOS';
}

export class AccountLoginRequest extends AccountIdentity {
  username: string = '';
  password?: string;
  type: string = 'account';
  autoLogin: boolean = true;
  secret?: string;
  verificationCode?: string;
  tfaCode?: string;
  deviceInfo: AccountDeviceInfo = new AccountDeviceInfo();
}

export class AccountUser {
  name: string = '';
  displayName: string = '';
}

export class AccountLoginResponse {
  token: string = '';
  challenge: string = '';
  secret?: string;
  user: AccountUser = new AccountUser();
}

export class AccountApiError extends Error {
  status: number;

  constructor(status: number) {
    super('Account API request failed');
    this.status = status;
  }
}

function readString(value: Object | undefined): string {
  return typeof value === 'string' ? value : '';
}

export function accountApiServer(api: string, rendezvous: string): string {
  try {
    if (!api.trim() && !rendezvous.trim()) {
      return DEFAULT_ACCOUNT_API;
    }
    if (!api.trim()) {
      let address = rendezvous.trim();
      if (!address.startsWith('[') && address.split(':').length > 2) {
        address = '[' + address + ']';
      }
      const id = url.URL.parseURL('http://' + address);
      if (!id.hostname || id.username || id.password || id.pathname !== '/' || id.search || id.hash) {
        return '';
      }
      const explicitPort = /:(\d+)$/.exec(address);
      const port = (explicitPort ? Number(explicitPort[1]) : DEFAULT_ID_PORT) - 2;
      return port > 0 ? 'http://' + id.hostname + ':' + String(port) : '';
    }
    const value = api.trim();
    const parsed = url.URL.parseURL(value.includes('://') ? value : 'https://' + value);
    if ((parsed.protocol !== 'https:' && parsed.protocol !== 'http:') || !parsed.hostname ||
      parsed.username || parsed.password || parsed.search || parsed.hash) {
      return '';
    }
    return parsed.origin + parsed.pathname.replace(/\/+$/, '');
  } catch (_) {
    return '';
  }
}

export function configuredAccountApiServer(): string {
  return accountApiServer(ffiGetOption('api-server'), ffiGetOption('custom-rendezvous-server'));
}

export function accountIdentity(): AccountIdentity {
  const identity = new AccountIdentity();
  identity.id = ffiGetServerId();
  if (!identity.id) {
    throw new Error('RustDesk device ID unavailable');
  }
  identity.uuid = ffiGetOption(DEVICE_UUID_OPTION);
  if (!identity.uuid) {
    const bytes = util.parseUUID(util.generateRandomUUID());
    identity.uuid = new util.Base64Helper().encodeToStringSync(bytes);
    if (ffiSetOption(DEVICE_UUID_OPTION, identity.uuid) !== 0 || ffiGetOption(DEVICE_UUID_OPTION) !== identity.uuid) {
      throw new Error('Account device UUID unavailable');
    }
  }
  return identity;
}

function parseUser(data: Record<string, Object>): AccountUser {
  const user = new AccountUser();
  user.name = readString(data['name']).trim();
  user.displayName = readString(data['display_name']).trim();
  return user;
}

export class AccountApi {
  private activeRequest: http.HttpRequest | undefined = undefined;

  cancel(): void {
    this.activeRequest?.destroy();
    this.activeRequest = undefined;
  }

  async login(server: string, input: AccountLoginRequest): Promise<AccountLoginResponse> {
    const data = await this.post(server, '/api/login', input);
    const reply = new AccountLoginResponse();
    const type = readString(data['type']);
    const challengeType = readString(data['tfa_type']);
    if (type === 'access_token') {
      reply.token = readString(data['access_token']);
    } else if (type === 'tfa_check' || (type === 'email_check' && challengeType === 'tfa_check')) {
      reply.challenge = 'tfa_check';
    } else if (type === 'email_check' && (!challengeType || challengeType === 'email_check')) {
      reply.challenge = 'email_check';
    }
    if (!reply.token && !reply.challenge) {
      throw new AccountApiError(0);
    }
    if (data['user'] && typeof data['user'] === 'object') {
      reply.user = parseUser(data['user'] as Record<string, Object>);
    }
    reply.secret = readString(data['secret']) || undefined;
    return reply;
  }

  async currentUser(server: string, identity: AccountIdentity, token: string): Promise<AccountUser> {
    const user = parseUser(await this.post(server, '/api/currentUser', identity, token));
    if (!user.name) {
      throw new AccountApiError(0);
    }
    return user;
  }

  async logout(server: string, identity: AccountIdentity, token: string): Promise<void> {
    await this.post(server, '/api/logout', identity, token, 4000);
  }

  private async post(server: string, path: string, body: Object, token: string = '',
    timeout: number = 12000): Promise<Record<string, Object>> {
    const request = http.createHttp();
    this.activeRequest = request;
    const headers: Record<string, string> = { 'Content-Type': 'application/json' };
    if (token) {
      headers['Authorization'] = 'Bearer ' + token;
    }
    try {
      const response = await request.request(server + path, {
        method: http.RequestMethod.POST,
        header: headers,
        extraData: JSON.stringify(body),
        expectDataType: http.HttpDataType.STRING,
        connectTimeout: timeout,
        readTimeout: timeout,
        maxRedirects: 0,
        maxLimit: 131072,
      });
      const data = parseJsonObject(typeof response.result === 'string' ? response.result : '');
      if (response.responseCode < 200 || response.responseCode >= 300 || data['error']) {
        throw new AccountApiError(response.responseCode);
      }
      return data;
    } finally {
      if (this.activeRequest === request) {
        this.activeRequest = undefined;
        request.destroy();
      }
    }
  }
}
