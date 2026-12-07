import { http } from '@kit.NetworkKit';
import { AccountSession } from './AccountSession';

const PAGE_SIZE = 100;

export class DirectoryPeer {
  id: string = '';
  alias: string = '';
  identity: string = '';
  platform: string = '';
  sameServer: boolean = true;
}

export class AddressBook {
  guid: string = '';
  name: string = '';
  legacy: boolean = false;
}

export class DirectoryError extends Error {
  status: number;

  constructor(status: number) {
    super('Could not load the device directory');
    this.status = status;
  }
}

function directoryString(value: Object | undefined): string {
  return typeof value === 'string' ? value.trim() : '';
}

function objectData(value: Object | null | undefined): Record<string, Object> | undefined {
  if (value && typeof value === 'object' && !Array.isArray(value)) {
    return value as Record<string, Object>;
  }
  return undefined;
}

function directoryPeers(entries: Object[]): DirectoryPeer[] {
  const peers = new Map<string, DirectoryPeer>();
  for (const entry of entries) {
    const record = objectData(entry);
    if (!record) {
      continue;
    }
    const id = directoryString(record['id']);
    if (!id) {
      continue;
    }
    const info = objectData(record['info']);
    const peer = new DirectoryPeer();
    peer.id = id;
    peer.alias = directoryString(record['alias']);
    peer.platform = directoryString(record['platform'] ?? info?.['os']).toLowerCase();
    peer.sameServer = record['same_server'] !== false && record['same_server'] !== 'false';
    peer.identity = [
      directoryString(record['username'] ?? info?.['username']),
      directoryString(record['hostname'] ?? info?.['device_name']),
    ].filter((part: string): boolean => part.length > 0).join('@');
    peers.set(id, peer);
  }
  return Array.from(peers.values());
}

export class AccountDirectoryApi {
  private session: AccountSession;
  private request: http.HttpRequest | undefined = undefined;
  private canceled: boolean = false;

  constructor(session: AccountSession) {
    this.session = session;
  }

  cancel(): void {
    this.canceled = true;
    this.request?.destroy();
    this.request = undefined;
  }

  async addressBooks(): Promise<AddressBook[]> {
    const personal = new AddressBook();
    try {
      const profile = await this.read('/api/ab/personal', http.RequestMethod.POST);
      personal.guid = directoryString(profile?.['guid']);
      if (!personal.guid) {
        throw new DirectoryError(0);
      }
    } catch (error) {
      if (error instanceof DirectoryError && error.status === 404) {
        personal.legacy = true;
        return [personal];
      }
      throw error as Error;
    }
    const books = new Map<string, AddressBook>();
    books.set(personal.guid, personal);
    try {
      const profiles = await this.pages('/api/ab/shared/profiles', http.RequestMethod.POST);
      for (const candidate of profiles) {
        const profile = objectData(candidate);
        const guid = directoryString(profile?.['guid']);
        const name = directoryString(profile?.['name']);
        if (guid && name && !books.has(guid)) {
          const book = new AddressBook();
          book.guid = guid;
          book.name = name;
          books.set(guid, book);
        }
      }
    } catch (error) {
      if (!(error instanceof DirectoryError && error.status === 404)) {
        throw error as Error;
      }
    }
    return Array.from(books.values());
  }

  async readAddressBook(book: AddressBook): Promise<DirectoryPeer[]> {
    if (!book.legacy) {
      return directoryPeers(await this.pages('/api/ab/peers', http.RequestMethod.POST,
        '&ab=' + encodeURIComponent(book.guid)));
    }
    const envelope = await this.read('/api/ab', http.RequestMethod.GET);
    if (envelope === null) {
      return [];
    }
    const raw = envelope['data'];
    const data = objectData(typeof raw === 'string' ? JSON.parse(raw) as Object : raw);
    if (!data || !Array.isArray(data['peers'])) {
      throw new DirectoryError(0);
    }
    return directoryPeers(data['peers'] as Object[]);
  }

  async accessibleDevices(): Promise<DirectoryPeer[]> {
    return directoryPeers(await this.pages('/api/peers', http.RequestMethod.GET, '&accessible=&status=1'));
  }

  private async pages(path: string, method: http.RequestMethod, params: string = ''): Promise<Object[]> {
    const entries: Object[] = [];
    let page = 1;
    let total = 0;
    do {
      const response = await this.read(path + '?current=' + page + '&pageSize=' + PAGE_SIZE + params, method);
      const rows = response?.['data'];
      const count = response?.['total'];
      if (page === 1 && (typeof count === 'number' || typeof count === 'string')) {
        total = Number(count);
      }
      if ((rows === null || rows === undefined) && (count === 0 || count === '0')) {
        return entries;
      }
      if (!Array.isArray(rows)) {
        throw new DirectoryError(0);
      }
      if (!rows.length) {
        break;
      }
      entries.push(...rows as Object[]);
      page++;
    } while ((page - 1) * PAGE_SIZE < total);
    return entries;
  }

  private async read(path: string, method: http.RequestMethod): Promise<Record<string, Object> | null> {
    if (this.canceled) {
      throw new DirectoryError(0);
    }
    const request = http.createHttp();
    this.request = request;
    const headers: Record<string, string> = {
      'Authorization': 'Bearer ' + this.session.token,
      'Content-Type': 'application/json',
    };
    if (method === http.RequestMethod.POST) {
      headers['Content-Length'] = '0';
    }
    try {
      const response = await request.request(this.session.server + path, {
        method,
        header: headers,
        expectDataType: http.HttpDataType.STRING,
        connectTimeout: 8000,
        readTimeout: 10000,
        maxRedirects: 0,
        maxLimit: 2097152,
      });
      if (response.responseCode !== 200) {
        throw new DirectoryError(response.responseCode);
      }
      const raw = typeof response.result === 'string' ? JSON.parse(response.result) as Object : null;
      const data = objectData(raw);
      if (directoryString(data?.['error']).toLowerCase().includes('retrieving accessible devices is disabled')) {
        throw new DirectoryError(403);
      }
      if (data?.['error'] || (raw !== null && !data)) {
        throw new DirectoryError(0);
      }
      return data ?? null;
    } finally {
      if (this.request === request) {
        request.destroy();
        this.request = undefined;
      }
    }
  }
}
