import { util } from '@kit.ArkTS';

export class ServerProfile {
  host: string = '';
  relay: string = '';
  api: string = '';
  key: string = '';

  isEmpty(): boolean {
    return this.host === '' && this.relay === '' && this.api === '' && this.key === '';
  }

  encode(): string {
    const bytes = new util.TextEncoder().encodeInto(JSON.stringify(this));
    const payload = new util.Base64Helper().encodeToStringSync(bytes, util.Type.BASIC_URL_SAFE);
    return payload.split('').reverse().join('');
  }

  static decode(text: string): ServerProfile | undefined {
    let json = text.trim();
    if (json.startsWith('config=')) {
      json = json.substring(7);
    }
    if (json.length === 0 || json.length > 8192) {
      return undefined;
    }
    try {
      if (!json.startsWith('{')) {
        let payload = json.split('').reverse().join('').replace(/-/g, '+').replace(/_/g, '/');
        payload = payload.padEnd(Math.ceil(payload.length / 4) * 4, '=');
        const bytes = new util.Base64Helper().decodeSync(payload);
        json = util.TextDecoder.create('utf-8').decodeToString(bytes);
      }
      const raw = JSON.parse(json) as Record<string, Object>;
      const keys = ['host', 'relay', 'api', 'key'];
      const seen = keys.filter((key: string): boolean => typeof raw[key] === 'string');
      if (seen.length === 0 || keys.some((key: string): boolean =>
        raw[key] !== undefined && typeof raw[key] !== 'string')) {
        return undefined;
      }
      const profile = new ServerProfile();
      profile.host = (raw['host'] as string | undefined)?.trim() ?? '';
      profile.relay = (raw['relay'] as string | undefined)?.trim() ?? '';
      profile.api = (raw['api'] as string | undefined)?.trim() ?? '';
      profile.key = (raw['key'] as string | undefined)?.trim() ?? '';
      return profile;
    } catch (_) {
      return undefined;
    }
  }
}
