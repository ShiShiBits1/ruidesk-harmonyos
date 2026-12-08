import { router, promptAction, SymbolGlyphModifier, uiMaterial } from '@kit.ArkUI';
import { BusinessError } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { preferences } from '@kit.ArkData';
import { ffiSessionNew, ffiSessionClose, ffiGetServerId,
         SESSION_KIND_CONTROL, SESSION_KIND_FILE_TRANSFER, SESSION_KIND_VIEW_CAMERA } from '../ohos_ffi';
import { evStr, parseJsonArray } from '../model/Utils';
import { globalEvents, RdeskEvent } from '../model/RdeskEvents';
import { discoverLanPeers, LanPeer } from '../model/LanDiscovery';
import { SettingsPanel } from '../components/SettingsPanel';
import { RenameDeviceDialog } from '../components/RenameDeviceDialog';
import { NAVIGATION_MATERIAL } from '../components/NavigationMaterial';
import { AccountDirectoryApi, AddressBook, DirectoryError, DirectoryPeer } from '../model/AccountDirectory';
import { accountIdentity, configuredAccountApiServer } from '../model/AccountApi';
import { getAccountSession } from '../model/AccountSession';
import { ScreenShareState } from '../model/ScreenShareSession';
import { Presence, PresenceIndicator, ServerCondition, ServerStatusLine } from '../components/PresenceIndicator';
import { configuredStatusEndpoint, MAX_STATUS_PEERS, queryableDeviceId, RendezvousProbe } from '../model/RendezvousStatus';

const LOG_DOMAIN = 0x5253;
const TAG = 'RustDeskIndex';

const PREF_STORE = 'rustdesk_index';
const PREF_KEY_RECENT = 'recent_list';
const PREF_KEY_FAVORITES = 'favorite_list';
const PREF_KEY_DEVICE_NAMES = 'device_names';
const PREF_KEY_PEER_DETAILS = 'peer_details';
const PREF_KEY_RELAY_PEERS = 'relay_peers';
const PREF_KEY_DEVICE_VIEW = 'device_view';
const RECENT_MAX = 10;
const GROUND = $r('app.color.desk_ground');
const INK = $r('app.color.desk_ink');
const MUTED = $r('app.color.desk_muted');
const ACCENT_TEXT = $r('app.color.desk_accent');
const ACCENT = '#1B6C80';
const BORDER = $r('app.color.desk_border');
const DEVICE_ROW_HEIGHT = 68;
const ADDRESS_BOOK_FILTER = 3;
const STATUS_INTERVAL_MS = 30000;
const LAN_RESULT_LIFETIME_MS = 60000;

class RecentEntry {
  peerId: string = '';
}

class PeerDetails {
  peerId: string = '';
  platform: string = '';
  identity: string = '';
}

class DeviceName {
  peerId: string = '';
  name: string = '';
}

@Entry
@Component
struct Index {
  @State peerIdInput: string = '';
  @State connecting: boolean = false;
  @StorageProp('rustdeskCoreReady') coreReady: boolean = false;
  @StorageProp('deskInForeground') @Watch('updatePresencePolling') private inForeground: boolean = true;
  @StorageProp('screenShareState') share: ScreenShareState = new ScreenShareState();
  @State recent: RecentEntry[] = [];
  @State favorites: string[] = [];
  @State deviceNames: DeviceName[] = [];
  @State peerDetails: PeerDetails[] = [];
  @State relayPeers: string[] = [];
  @State renameOpen: boolean = false;
  @State renameTarget: string = '';
  @State lanPeers: LanPeer[] = [];
  @State section: number = 0;
  @State deviceFilter: number = 0;
  @State deviceView: string = 'list';
  @State cardColumns: number = 2;
  @State directoryDevices: DirectoryPeer[] = [];
  @State addressBooks: AddressBook[] = [];
  @State bookIndex: number = 0;
  @State directoryMessage: Resource | undefined = undefined;
  @State directoryLoading: boolean = false;
  @State forceRelay: boolean = false;
  @State discovering: boolean = false;
  @State discoveryError: boolean = false;
  @State discovered: boolean = false;
  @State compact: boolean = false;
  @State serverCondition: ServerCondition = ServerCondition.Checking;
  @State onlinePeers: Map<string, boolean> = new Map<string, boolean>();
  @State lanDiscoveredAt: number = 0;
  @State statusCheckedAt: number = 0;
  private presenceProbe: RendezvousProbe | undefined = undefined;
  private presenceTimer: number = -1;
  private pageVisible: boolean = false;
  private presenceScope: string = '';
  private statusDeviceStart: number = 0;
  private recentStore: preferences.Preferences | undefined = undefined;
  private directoryApi: AccountDirectoryApi | undefined = undefined;
  private pendingDeviceAction: (() => void) | undefined = undefined;
  private outboundPeer: string = '';
  private outboundSession: string = '';
  private readonly deviceScroller = new ListScroller();
  private readonly tabs = new TabsController();
  private readonly tabMaterial = new uiMaterial.ImmersiveMaterial({
    style: uiMaterial.ImmersiveStyle.ULTRA_THIN,
    colorInvert: true,
    interactive: true,
    lightEffect: { color: Color.White },
  });
  private readonly menuMaterial = new uiMaterial.ImmersiveMaterial({
    style: uiMaterial.ImmersiveStyle.THICK,
  });
  private readonly sheetMaterial = new uiMaterial.ImmersiveMaterial({
    style: uiMaterial.ImmersiveStyle.ULTRA_THICK,
  });

  aboutToAppear(): void {
    this.loadRecent();
    globalEvents.subscribe(this.onPeerInfo);
  }

  aboutToDisappear(): void {
    globalEvents.unsubscribe(this.onPeerInfo);
    this.cancelDirectoryRequest();
    this.stopPresencePolling();
  }

  private readonly onPeerInfo = (event: RdeskEvent): void => {
    if (event.name !== 'peer_info' || this.outboundSession.length === 0 ||
      event.get('sid') !== this.outboundSession) {
      return;
    }
    const device = new PeerDetails();
    device.peerId = this.outboundPeer;
    device.platform = event.get('platform').trim().toLowerCase();
    device.identity = [event.get('username'), event.get('hostname')]
      .filter((part: string): boolean => part.length > 0).join('@');
    if (device.platform || device.identity) {
      this.peerDetails = [device, ...this.peerDetails.filter((entry: PeerDetails): boolean =>
        entry.peerId !== device.peerId)];
      this.saveDeviceData();
    }
  };

  private loadRecent(): void {
    try {
      const store = preferences.getPreferencesSync(getContext(this), { name: PREF_STORE });
      this.recentStore = store;
      const raw = store.getSync(PREF_KEY_RECENT, '') as string;
      const view = store.getSync(PREF_KEY_DEVICE_VIEW, 'list') as string;
      this.deviceView = view === 'grid' || view === 'compact' ? view : 'list';
      this.favorites = (store.getSync(PREF_KEY_FAVORITES, []) as string[]).filter((id: string): boolean =>
        typeof id === 'string' && id.length > 0);
      const list: RecentEntry[] = [];
      const seen = new Set<string>();
      for (const entry of parseJsonArray(raw)) {
        const peerId = typeof entry?.['peerId'] === 'string' ? this.normalizePeerId(entry['peerId'] as string) : '';
        if (peerId && !seen.has(peerId)) {
          seen.add(peerId);
          const item = new RecentEntry();
          item.peerId = peerId;
          list.push(item);
        }
      }
      this.recent = list.slice(0, RECENT_MAX);
      this.relayPeers = (store.getSync(PREF_KEY_RELAY_PEERS, []) as string[]).filter((id: string): boolean =>
        typeof id === 'string' && id.length > 0);
      const details: PeerDetails[] = [];
      for (const entry of parseJsonArray(store.getSync(PREF_KEY_PEER_DETAILS, '') as string)) {
        if (typeof entry?.['peerId'] === 'string') {
          const item = new PeerDetails();
          item.peerId = entry['peerId'] as string;
          item.platform = evStr(entry['platform']);
          item.identity = evStr(entry['identity']);
          details.push(item);
        }
      }
      this.peerDetails = details;
      const names: DeviceName[] = [];
      for (const entry of parseJsonArray(store.getSync(PREF_KEY_DEVICE_NAMES, '') as string)) {
        if (typeof entry?.['peerId'] === 'string' && typeof entry?.['name'] === 'string') {
          const alias = new DeviceName();
          alias.peerId = entry['peerId'] as string;
          alias.name = (entry['name'] as string).trim();
          if (alias.peerId && alias.name) {
            names.push(alias);
          }
        }
      }
      this.deviceNames = names;
    } catch (error) {
      hilog.warn(LOG_DOMAIN, TAG, 'load recent failed: %{public}d', (error as BusinessError).code);
    }
  }

  private saveDeviceData(): void {
    if (this.recentStore === undefined) {
      return;
    }
    try {
      this.recentStore.putSync(PREF_KEY_RECENT, JSON.stringify(this.recent));
      this.recentStore.putSync(PREF_KEY_FAVORITES, this.favorites);
      this.recentStore.putSync(PREF_KEY_PEER_DETAILS, JSON.stringify(this.peerDetails));
      this.recentStore.putSync(PREF_KEY_RELAY_PEERS, this.relayPeers);
      this.recentStore.putSync(PREF_KEY_DEVICE_VIEW, this.deviceView);
      this.recentStore.flush().catch((error: BusinessError) => {
        hilog.warn(LOG_DOMAIN, TAG, 'flush recent failed: %{public}d', error.code);
      });
    } catch (error) {
      hilog.warn(LOG_DOMAIN, TAG, 'save recent failed: %{public}d', (error as BusinessError).code);
    }
  }

  private normalizePeerId(target: string): string {
    return target.replace(/\s+/g, '').replace(/：/g, ':');
  }

  private toggleDeviceRelay(target: string): void {
    this.relayPeers = this.relayPeers.includes(target)
      ? this.relayPeers.filter((id: string): boolean => id !== target) : [target, ...this.relayPeers];
    this.saveDeviceData();
  }

  private devicePlatform(target: string): string {
    return this.peerDetails.find((peer: PeerDetails): boolean => peer.peerId === target)?.platform ?? '';
  }

  private deviceIdentity(target: string): string {
    return this.peerDetails.find((peer: PeerDetails): boolean => peer.peerId === target)?.identity ?? '';
  }

  private devicePlatformKey(device: DirectoryPeer): string {
    const platform = (device.platform || this.devicePlatform(device.id)).trim().toLowerCase();
    switch (platform) {
      case 'windows':
      case 'linux':
      case 'android':
      case 'ios':
        return platform;
      case 'mac':
      case 'mac os':
      case 'macos':
      case 'osx':
      case 'darwin':
        return 'macos';
      case 'harmonyos':
      case 'ohos':
      case 'openharmony':
        return 'harmonyos';
      default:
        return '';
    }
  }

  private devicePlatformName(key: string): Resource {
    switch (key) {
      case 'windows': return $r('app.string.device_platform_windows');
      case 'macos': return $r('app.string.device_platform_macos');
      case 'linux': return $r('app.string.device_platform_linux');
      case 'android': return $r('app.string.device_platform_android');
      case 'ios': return $r('app.string.device_platform_ios');
      case 'harmonyos': return $r('app.string.device_platform_harmonyos');
      default: return $r('app.string.device_platform_unknown');
    }
  }

  private devicePlatformColor(key: string): ResourceColor {
    switch (key) {
      case 'windows': return '#385C86';
      case 'macos': return '#695274';
      case 'linux': return '#855331';
      case 'android': return '#36705A';
      case 'ios': return '#5A567F';
      case 'harmonyos': return '#2D6974';
      default: return '#4C6067';
    }
  }

  private devicePlatformImage(key: string): Resource | undefined {
    switch (key) {
      case 'windows': return $r('app.media.device_windows');
      case 'macos': return $r('app.media.device_macos');
      case 'linux': return $r('app.media.device_linux');
      case 'android': return $r('app.media.device_android');
      default: return undefined;
    }
  }

  private deviceRowHeight(): number {
    return this.deviceView === 'compact' ? 54 : DEVICE_ROW_HEIGHT;
  }

  private setDeviceView(view: string): void {
    this.deviceScroller.closeAllSwipeActions();
    this.deviceView = view;
    this.statusDeviceStart = 0;
    this.saveDeviceData();
    this.refreshPresence();
  }

  private localDevice(id: string, name: string = '', detail: string = ''): DirectoryPeer {
    const device = new DirectoryPeer();
    device.id = id;
    device.alias = name;
    device.identity = detail;
    return device;
  }

  private currentDevices(): DirectoryPeer[] {
    if (this.deviceFilter === 0) {
      return this.recent.map((item: RecentEntry): DirectoryPeer => this.localDevice(item.peerId));
    }
    if (this.deviceFilter === 1) {
      return this.favorites.map((id: string): DirectoryPeer => this.localDevice(id));
    }
    if (this.deviceFilter === 2) {
      return this.lanPeers.map((peer: LanPeer): DirectoryPeer =>
        this.localDevice(peer.id, peer.name, peer.id + ' · ' + peer.address));
    }
    return this.directoryDevices;
  }

  private deviceCardRows(): DirectoryPeer[][] {
    const devices = this.currentDevices();
    const rows: DirectoryPeer[][] = [];
    for (let offset = 0; offset < devices.length; offset += this.cardColumns) {
      rows.push(devices.slice(offset, offset + this.cardColumns));
    }
    return rows;
  }

  private cancelDirectoryRequest(): void {
    this.directoryApi?.cancel();
    this.directoryApi = undefined;
    this.directoryLoading = false;
  }

  private selectDeviceFilter(filter: number): void {
    this.deviceScroller.closeAllSwipeActions();
    if (this.deviceFilter === filter) {
      return;
    }
    this.cancelDirectoryRequest();
    this.deviceFilter = filter;
    this.statusDeviceStart = 0;
    this.refreshPresence();
    if (filter >= ADDRESS_BOOK_FILTER) {
      this.addressBooks = [];
      this.bookIndex = 0;
      this.refreshDirectory();
    }
  }

  private async refreshDirectory(reloadBooks: boolean = true): Promise<void> {
    this.cancelDirectoryRequest();
    this.directoryDevices = [];
    this.directoryMessage = undefined;
    const booksFilter = this.deviceFilter === ADDRESS_BOOK_FILTER;
    let api: AccountDirectoryApi;
    try {
      const server = configuredAccountApiServer();
      const session = server ? getAccountSession(server, accountIdentity()) : undefined;
      if (!session) {
        this.addressBooks = [];
        this.bookIndex = 0;
        this.directoryMessage = $r('app.string.directory_sign_in');
        return;
      }
      api = new AccountDirectoryApi(session);
    } catch (_) {
      this.addressBooks = [];
      this.bookIndex = 0;
      this.directoryMessage = $r('app.string.directory_load_error');
      return;
    }
    this.directoryApi = api;
    this.directoryLoading = true;
    try {
      if (booksFilter && (reloadBooks || !this.addressBooks.length)) {
        const selectedGuid = this.addressBooks[this.bookIndex]?.guid;
        const books = await api.addressBooks();
        if (this.directoryApi !== api) {
          return;
        }
        this.addressBooks = books;
        this.bookIndex = Math.max(0, books.findIndex((book: AddressBook): boolean => book.guid === selectedGuid));
      }
      const entries = booksFilter ? await api.readAddressBook(this.addressBooks[this.bookIndex]) :
        await api.accessibleDevices();
      if (this.directoryApi === api) {
        this.directoryDevices = entries;
        this.statusDeviceStart = 0;
        this.refreshPresence();
      }
    } catch (error) {
      if (this.directoryApi === api) {
        if (error instanceof DirectoryError && error.status === 401) {
          this.directoryMessage = $r('app.string.directory_sign_in');
        } else if (error instanceof DirectoryError && (error.status === 403 || error.status === 404)) {
          this.directoryMessage = $r('app.string.directory_unavailable');
        } else {
          this.directoryMessage = $r('app.string.directory_load_error');
        }
      }
    } finally {
      if (this.directoryApi === api) {
        this.directoryApi = undefined;
        this.directoryLoading = false;
      }
    }
  }

  private presenceFor(device: DirectoryPeer): Presence {
    if (this.deviceFilter === 2) {
      return this.lanDiscoveredAt > 0 && this.statusCheckedAt - this.lanDiscoveredAt < LAN_RESULT_LIFETIME_MS
        ? Presence.OnLan : Presence.Unknown;
    }
    if (!device.sameServer) {
      return Presence.Unknown;
    }
    const online = this.onlinePeers.get(device.id);
    if (online === undefined) {
      return Presence.Unknown;
    }
    return online ? Presence.Online : Presence.Offline;
  }

  private stopPresencePolling(): void {
    if (this.presenceTimer >= 0) {
      clearInterval(this.presenceTimer);
      this.presenceTimer = -1;
    }
    this.presenceProbe?.cancel();
    this.presenceProbe = undefined;
  }

  private async refreshPresence(): Promise<void> {
    if (!this.inForeground || !this.pageVisible || this.presenceTimer < 0 || this.section === 2 || !this.coreReady) {
      return;
    }
    this.statusCheckedAt = Date.now();
    this.presenceProbe?.cancel();
    const endpoint = configuredStatusEndpoint();
    const scope = endpoint ? endpoint.wsUrl || (endpoint.host + ':' + endpoint.port) : '';
    if (scope !== this.presenceScope) {
      this.presenceScope = scope;
      this.onlinePeers = new Map<string, boolean>();
      this.serverCondition = ServerCondition.Checking;
    }
    if (!endpoint) {
      this.serverCondition = ServerCondition.NoResponse;
      return;
    }
    const ids = this.section === 1 && this.deviceFilter !== 2 ?
      this.currentDevices().slice(this.statusDeviceStart, this.statusDeviceStart + MAX_STATUS_PEERS)
        .filter((device: DirectoryPeer): boolean => device.sameServer && queryableDeviceId(device.id))
        .map((device: DirectoryPeer): string => device.id) : [];
    const probe = new RendezvousProbe();
    this.presenceProbe = probe;
    const result = await probe.query(endpoint, ffiGetServerId(), ids);
    if (this.presenceProbe !== probe) {
      return;
    }
    this.presenceProbe = undefined;
    this.serverCondition = result === undefined ? ServerCondition.NoResponse : ServerCondition.Responding;
    this.onlinePeers = result ?? new Map<string, boolean>();
  }

  private updateVisibleStatusPage(start: number): void {
    const columns = this.deviceView === 'grid' ? this.cardColumns : 1;
    const stride = MAX_STATUS_PEERS / 2;
    const offset = Math.floor(Math.max(0, start - 3) * columns / stride) * stride;
    if (offset !== this.statusDeviceStart) {
      this.statusDeviceStart = offset;
      this.refreshPresence();
    }
  }

  private closeDeviceMenu(): void {
    const action = this.pendingDeviceAction;
    this.pendingDeviceAction = undefined;
    action?.();
  }

  private toggleFavorite(target: string): void {
    this.favorites = this.favorites.includes(target) ? this.favorites.filter((id: string): boolean => id !== target)
      : [target, ...this.favorites];
    this.saveDeviceData();
  }

  private deviceName(peerId: string): string {
    return this.deviceNames.find((device: DeviceName): boolean => device.peerId === peerId)?.name ?? '';
  }

  private openRenameDialog(peerId: string): void {
    this.renameTarget = peerId;
    this.renameOpen = true;
  }

  private saveDeviceName(peerId: string, name: string): boolean {
    if (name === this.deviceName(peerId)) {
      return true;
    }
    const store = this.recentStore;
    if (!store) {
      return false;
    }
    const names = this.deviceNames.filter((device: DeviceName): boolean => device.peerId !== peerId);
    if (name) {
      const alias = new DeviceName();
      alias.peerId = peerId;
      alias.name = name;
      names.push(alias);
    }
    try {
      store.putSync(PREF_KEY_DEVICE_NAMES, JSON.stringify(names));
      store.flushSync();
      this.deviceNames = names;
      return true;
    } catch (error) {
      hilog.warn(LOG_DOMAIN, TAG, 'save device name failed: %{public}d', (error as BusinessError).code);
      try {
        store.putSync(PREF_KEY_DEVICE_NAMES, JSON.stringify(this.deviceNames));
      } catch (restoreError) {
        hilog.warn(LOG_DOMAIN, TAG, 'restore device name failed: %{public}d', (restoreError as BusinessError).code);
      }
      return false;
    }
  }

  private async discoverDevices(): Promise<void> {
    if (this.discovering) {
      return;
    }
    this.discovering = true;
    this.lanDiscoveredAt = 0;
    this.discoveryError = false;
    this.lanPeers = [];
    try {
      this.lanPeers = await discoverLanPeers();
      this.lanDiscoveredAt = Date.now();
    } catch (error) {
      hilog.warn(LOG_DOMAIN, TAG, 'LAN discovery failed: %{public}d', (error as BusinessError).code);
      this.discoveryError = true;
    } finally {
      this.discovered = true;
      this.discovering = false;
    }
  }

  private addRecent(peerId: string): void {
    const item = new RecentEntry();
    item.peerId = peerId;
    this.recent = [item, ...this.recent.filter((entry: RecentEntry): boolean =>
      entry.peerId !== peerId)].slice(0, RECENT_MAX);
    this.saveDeviceData();
  }

  private removeRecent(peerId: string): void {
    this.recent = this.recent.filter((entry: RecentEntry): boolean => entry.peerId !== peerId);
    this.saveDeviceData();
  }

  private connect(sessionKind: number, target: string = this.peerIdInput, relay: boolean = this.forceRelay): void {
    const pid = this.normalizePeerId(target);
    if (pid.length === 0) {
      promptAction.showToast({ message: $r('app.string.input_peer_id'), duration: 2000 });
      return;
    }
    if (!this.coreReady || this.connecting) {
      return;
    }
    this.connecting = true;
    const uuid = ffiSessionNew(pid, sessionKind, '', relay);
    if (uuid.length === 0) {
      this.connecting = false;
      promptAction.showToast({ message: $r('app.string.create_session_failed'), duration: 3000 });
      return;
    }
    const url = sessionKind === SESSION_KIND_FILE_TRANSFER ? 'pages/FileTransferPage'
                                                           : 'pages/RemotePage';
    this.outboundPeer = pid;
    this.outboundSession = uuid;
    const params = new SessionParams();
    params.uuid = uuid;
    params.peerId = pid;
    params.sessionKind = sessionKind;
    router.pushUrl({ url: url, params: params }).then(() => {
      this.addRecent(pid);
    }).catch((e: BusinessError) => {
      hilog.error(LOG_DOMAIN, TAG, 'pushUrl failed: %{public}s', `${e.message}`);
      // The session was created before navigation; do not leak it.
      ffiSessionClose(uuid);
      this.outboundSession = '';
      promptAction.showToast({ message: $r('app.string.create_session_failed'), duration: 3000 });
      this.connecting = false;
    });
  }

  private updatePresencePolling(): void {
    if (!this.pageVisible || !this.inForeground) {
      this.stopPresencePolling();
      return;
    }
    if (this.presenceTimer < 0) {
      this.serverCondition = ServerCondition.Checking;
      this.onlinePeers = new Map<string, boolean>();
      this.presenceTimer = setInterval(() => { this.refreshPresence(); }, STATUS_INTERVAL_MS);
    }
    this.refreshPresence();
  }

  onPageShow(): void {
    this.connecting = false;
    this.pageVisible = true;
    this.updatePresencePolling();
  }

  onPageHide(): void {
    this.pageVisible = false;
    this.stopPresencePolling();
  }

  onBackPress(): boolean {
    if (this.section !== 0) {
      this.tabs.changeIndex(0);
      return true;
    }
    return false;
  }

  @Builder
  connectionForm() {
    Column({ space: this.compact ? 8 : 12 }) {
      Text($r('app.string.connect_device'))
        .fontSize(this.compact ? 21 : 24)
        .fontWeight(FontWeight.Bold)
        .fontColor(INK)
      if (!this.compact) {
        Text($r('app.string.connection_instruction')).fontSize(14).fontColor(MUTED)
      }
      if (this.coreReady) {
        ServerStatusLine({ condition: this.serverCondition, onRefresh: () => { this.refreshPresence(); } })
      }
      Text($r('app.string.remote_device_id'))
        .fontSize(14)
        .fontWeight(FontWeight.Medium)
        .fontColor(INK)
        .margin({ top: 6 })
      TextInput({ placeholder: $r('app.string.peer_id_hint'), text: this.peerIdInput })
        .type(InputType.Normal)
        .enableKeyboardOnFocus(false)
        .enterKeyType(EnterKeyType.Go)
        .width('100%')
        .height(this.compact ? 46 : 54)
        .fontSize(21)
        .fontFamily('monospace')
        .fontColor(INK)
        .placeholderColor(MUTED)
        .backgroundColor($r('app.color.desk_field'))
        .border({ color: BORDER, width: 1, radius: 8 })
        .accessibilityText($r('app.string.remote_device_id'))
        .onChange((value: string) => { this.peerIdInput = value; })
        .onSubmit(() => { this.connect(SESSION_KIND_CONTROL); })
      if (!this.compact) {
        this.connectionAction(this.connecting ? $r('app.string.connecting') : $r('app.string.remote_control'),
          SESSION_KIND_CONTROL, true, true)
      }
      Row({ space: 12 }) {
        if (this.compact) {
          this.connectionAction(this.connecting ? $r('app.string.connecting') : $r('app.string.remote_control'),
            SESSION_KIND_CONTROL, true)
        }
        this.connectionAction($r('app.string.file_transfer'), SESSION_KIND_FILE_TRANSFER, false)
        this.connectionAction($r('app.string.view_camera'), SESSION_KIND_VIEW_CAMERA, false)
      }
      .width('100%')
      Row() {
        Text($r('app.string.force_relay_option')).fontSize(14).fontColor(INK).layoutWeight(1)
        Toggle({ type: ToggleType.Switch, isOn: this.forceRelay })
          .accessibilityText($r('app.string.force_relay_option'))
          .onChange((checked: boolean) => { this.forceRelay = checked; })
      }
      .width('100%')
      .height(44)
      if (!this.coreReady) {
        Text($r('app.string.core_unavailable'))
          .fontSize(13)
          .fontColor($r('app.color.desk_warning'))
          .padding({ top: 4, bottom: 4 })
      }
    }
    .alignItems(HorizontalAlign.Start)
    .width('100%')
  }

  @Builder
  connectionAction(label: Resource, kind: number, primary: boolean, fullWidth: boolean = false) {
    Stack() {
      if (this.coreReady && !this.connecting && this.peerIdInput.trim().length > 0) {
        Button(label, { type: ButtonType.Normal })
          .width('100%')
          .height('100%')
          .borderRadius(8)
          .fontColor(primary ? Color.White : INK)
          .backgroundColor(primary ? ACCENT : $r('app.color.desk_surface'))
          .border({ width: primary ? 0 : 1, color: $r('app.color.desk_control_outline') })
          .onClick(() => { this.connect(kind); })
      } else {
        Text(label)
          .width('100%')
          .height('100%')
          .fontSize(14)
          .fontWeight(FontWeight.Medium)
          .fontColor(MUTED)
          .textAlign(TextAlign.Center)
          .borderRadius(8)
          .backgroundColor($r('app.color.desk_field'))
          .border({ width: 1, color: $r('app.color.desk_control_outline') })
          .accessibilityRole(AccessibilityRoleType.BUTTON)
          .enabled(false)
      }
    }
    .width(fullWidth ? '100%' : undefined)
    .layoutWeight(fullWidth ? 0 : 1)
    .height(fullWidth ? 48 : 44)
  }

  @Builder
  deviceAction(label: Resource, color: ResourceColor, actionId: string, action: () => void) {
    Button(label, { type: ButtonType.Normal })
      .id(actionId)
      .width(72)
      .height(this.deviceRowHeight())
      .padding({ left: 4, right: 4 })
      .borderRadius(0)
      .labelStyle({ maxLines: 1, overflow: TextOverflow.Ellipsis, minFontSize: 11, maxFontSize: 14 })
      .fontColor('#FFFFFF')
      .backgroundColor(color)
      .onClick(() => {
        this.deviceScroller.closeAllSwipeActions();
        action();
      })
  }

  @Builder
  deviceActions(target: string, canDelete: boolean) {
    Row() {
      this.deviceAction(this.favorites.includes(target) ? $r('app.string.remove_favorite') :
        $r('app.string.swipe_favorite'), ACCENT, 'device_swipe_favorite', () => { this.toggleFavorite(target); })
      this.deviceAction($r('app.string.swipe_rename'), '#53606B', 'device_swipe_rename',
        () => { this.openRenameDialog(target); })
      if (canDelete) {
        this.deviceAction($r('app.string.swipe_delete'), '#AA3641', 'device_swipe_delete',
          () => { this.removeRecent(target); })
      }
    }
    .height(this.deviceRowHeight())
  }

  @Builder
  menuAction(label: Resource, icon: Resource, actionId: string, color: ResourceColor, action: () => void) {
    MenuItem({ content: label, symbolStartIcon: new SymbolGlyphModifier(icon).fontColor([color]) })
      .id(actionId)
      .contentFontColor(color)
      .onChange(() => { this.pendingDeviceAction = action; })
  }

  @Builder
  deviceMenu(target: string, canDelete: boolean) {
    Menu() {
      MenuItemGroup() {
        this.menuAction($r('app.string.remote_control'), $r('sys.symbol.display'), 'device_menu_control', INK,
          () => { this.connect(SESSION_KIND_CONTROL, target, this.relayPeers.includes(target)); })
        this.menuAction($r('app.string.file_transfer'), $r('sys.symbol.folder'), 'device_menu_files', INK,
          () => { this.connect(SESSION_KIND_FILE_TRANSFER, target, this.relayPeers.includes(target)); })
        this.menuAction($r('app.string.view_camera'), $r('sys.symbol.video'), 'device_menu_camera', INK,
          () => { this.connect(SESSION_KIND_VIEW_CAMERA, target, this.relayPeers.includes(target)); })
        MenuItem({ content: $r('app.string.device_force_relay') })
          .id('device_menu_relay')
          .selectIcon(true)
          .selected(this.relayPeers.includes(target))
          .onChange(() => { this.pendingDeviceAction = () => { this.toggleDeviceRelay(target); }; })
      }
      MenuItemGroup() {
        this.menuAction(this.favorites.includes(target) ? $r('app.string.remove_favorite') :
          $r('app.string.swipe_favorite'), $r('sys.symbol.star'), 'device_menu_favorite', INK,
          () => { this.toggleFavorite(target); })
        this.menuAction($r('app.string.swipe_rename'), $r('sys.symbol.text_clipboard'), 'device_menu_rename', INK,
          () => { this.openRenameDialog(target); })
        if (canDelete) {
          this.menuAction($r('app.string.swipe_delete'), $r('sys.symbol.trash'), 'device_menu_delete', '#A72B30',
            () => { this.removeRecent(target); })
        }
      }
    }
    .width(240)
  }

  @Builder
  renameSheet() {
    RenameDeviceDialog({
      peerId: this.renameTarget,
      initialName: this.deviceName(this.renameTarget),
      onSave: (name: string): boolean => this.saveDeviceName(this.renameTarget, name),
      onClose: () => { this.renameOpen = false; },
    })
  }

  @Builder
  deviceMenuButton(target: string, canDelete: boolean) {
    Button({ type: ButtonType.Normal }) {
      Text('⋮').fontSize(23).fontColor(MUTED).accessibilityLevel('no')
    }
    .id('device_more')
    .accessibilityText($r('app.string.device_options'))
    .width(44)
    .height(44)
    .padding(0)
    .borderRadius(8)
    .backgroundColor(Color.Transparent)
    .bindMenu(this.deviceMenu(target, canDelete), {
      placement: Placement.BottomRight,
      systemMaterial: this.menuMaterial,
      onDisappear: () => { this.closeDeviceMenu(); },
    })
  }

  @Builder
  deviceLabels(device: DirectoryPeer, showPresence: boolean = true) {
    Column({ space: this.deviceView === 'compact' ? 2 : 4 }) {
      Row({ space: 6 }) {
        Text(this.deviceName(device.id) || device.alias || device.id)
          .fontFamily(!this.deviceName(device.id) && !device.alias ? 'monospace' : undefined)
          .fontSize(this.deviceView === 'compact' ? 14 : 16)
          .fontColor(INK)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .layoutWeight(1)
        if (showPresence) {
          PresenceIndicator({ presence: this.presenceFor(device) })
        }
      }
      .width('100%')
      if ((showPresence && this.devicePlatformKey(device).length > 0) ||
        device.identity || this.deviceIdentity(device.id) || this.deviceName(device.id) || device.alias) {
        Row({ space: 5 }) {
          if (showPresence && this.devicePlatformKey(device).length > 0) {
            Text(this.devicePlatformName(this.devicePlatformKey(device)))
              .fontSize(12)
              .fontColor(ACCENT_TEXT)
              .maxLines(1)
          }
          if (device.identity || this.deviceIdentity(device.id) || this.deviceName(device.id) || device.alias) {
            Text(device.identity || this.deviceIdentity(device.id) || device.id)
              .fontSize(12)
              .fontColor(MUTED)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .layoutWeight(1)
          }
        }.width('100%')
      }
    }
    .layoutWeight(1)
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  devicePlatformIcon(key: string, large: boolean) {
    Column({ space: 3 }) {
      if (this.devicePlatformImage(key)) {
        Image(this.devicePlatformImage(key))
          .width(large ? 38 : 25)
          .height(large ? 38 : 25)
          .objectFit(ImageFit.Contain)
          .accessibilityLevel('no')
      } else {
        SymbolGlyph(key === 'ios' || key === 'harmonyos' ? $r('sys.symbol.phone') : $r('sys.symbol.display'))
          .fontSize(large ? 31 : 19)
          .fontColor([Color.White])
          .accessibilityLevel('no')
      }
      if (large) {
        Text(this.devicePlatformName(key))
          .fontSize(12)
          .fontColor(Color.White)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
    }
    .width(large ? '100%' : 34)
    .height(large ? 65 : 34)
    .justifyContent(FlexAlign.Center)
    .borderRadius(large ? 0 : 8)
    .backgroundColor(this.devicePlatformColor(key))
    .accessibilityText(this.devicePlatformName(key))
  }

  @Builder
  deviceItem(device: DirectoryPeer, canDelete: boolean) {
    ListItem() {
      Row() {
        Row({ space: 12 }) {
          this.devicePlatformIcon(this.devicePlatformKey(device), false)
          this.deviceLabels(device)
        }
        .height('100%')
        .layoutWeight(1)
        .padding({ left: 20, right: 4 })
        .onClick(() => { this.connect(SESSION_KIND_CONTROL, device.id, this.relayPeers.includes(device.id)); })
        this.deviceMenuButton(device.id, canDelete)
      }
      .width('100%')
      .height(this.deviceRowHeight())
      .padding({ right: 10 })
      .backgroundColor($r('app.color.desk_surface'))
    }
    .swipeAction({ end: (): void => { this.deviceActions(device.id, canDelete); }, edgeEffect: SwipeEdgeEffect.Spring })
  }

  @Builder
  deviceCard(device: DirectoryPeer, canDelete: boolean) {
    Column() {
      Column() {
        this.devicePlatformIcon(this.devicePlatformKey(device), true)
        Row() {
          PresenceIndicator({ presence: this.presenceFor(device) })
        }
        .height(24)
        .width('100%')
        .padding({ left: 10, right: 10 })
        .backgroundColor($r('app.color.desk_soft'))
      }
      .width('100%')
      .onClick(() => { this.connect(SESSION_KIND_CONTROL, device.id, this.relayPeers.includes(device.id)); })
      Row() {
        Row() {
          this.deviceLabels(device, false)
        }
        .layoutWeight(1)
        .height(52)
        .padding({ left: 10 })
        .onClick(() => { this.connect(SESSION_KIND_CONTROL, device.id, this.relayPeers.includes(device.id)); })
        this.deviceMenuButton(device.id, canDelete)
      }
      .width('100%')
      .height(52)
    }
    .layoutWeight(1)
    .backgroundColor($r('app.color.desk_surface'))
    .border({ width: 1, color: BORDER, radius: 12 })
    .clip(true)
  }

  @Builder
  deviceViewOption(view: string, label: Resource, icon: Resource) {
    MenuItem({ content: label, symbolStartIcon: new SymbolGlyphModifier(icon).fontColor([ACCENT_TEXT]) })
      .id('device_view_' + view)
      .selectIcon(true)
      .selected(this.deviceView === view)
      .onChange(() => { this.setDeviceView(view); })
  }

  @Builder
  deviceViewMenu() {
    Menu() {
      MenuItemGroup({ header: $r('app.string.change_device_view') }) {
        this.deviceViewOption('grid', $r('app.string.device_view_grid'), $r('sys.symbol.square_grid_2x2'))
        this.deviceViewOption('list', $r('app.string.device_view_list'), $r('sys.symbol.line_3_horizontal'))
        this.deviceViewOption('compact', $r('app.string.device_view_compact'), $r('sys.symbol.slider_horizontal_2_1'))
      }
    }
    .width(188)
  }

  @Builder
  filterButton(label: Resource, filter: number, weight: number = 1) {
    Button(label, { type: ButtonType.Normal })
      .layoutWeight(weight)
      .height(44)
      .padding({ left: 2, right: 2 })
      .labelStyle({ maxLines: 1, overflow: TextOverflow.Ellipsis, minFontSize: 12, maxFontSize: 14 })
      .borderRadius(8)
      .fontColor(this.deviceFilter === filter ? ACCENT_TEXT : INK)
      .backgroundColor(this.deviceFilter === filter ? GROUND : Color.Transparent)
      .accessibilitySelected(this.deviceFilter === filter)
      .onClick(() => { this.selectDeviceFilter(filter); })
  }

  @Builder
  deviceListMessage(message: Resource) {
    ListItem() {
      Text(message)
        .fontSize(14)
        .fontColor(MUTED)
        .width('100%')
        .padding({ left: 20, right: 20, top: 14, bottom: 14 })
    }
  }

  @Builder
  deviceDirectory() {
    List({ scroller: this.deviceScroller }) {
      ListItem() {
        Column({ space: 10 }) {
          Row() {
            Text($r('app.string.devices_tab')).fontSize(24).fontWeight(FontWeight.Bold).fontColor(INK).layoutWeight(1)
            Button({ type: ButtonType.Normal }) {
              SymbolGlyph(this.deviceView === 'grid' ? $r('sys.symbol.square_grid_2x2') :
                $r('sys.symbol.line_3_horizontal')).fontSize(20).fontColor([ACCENT_TEXT]).accessibilityLevel('no')
            }
            .id('device_view_menu')
            .width(44)
            .height(44)
            .padding(0)
            .borderRadius(9)
            .backgroundColor(GROUND)
            .accessibilityText($r('app.string.change_device_view'))
            .bindMenu(this.deviceViewMenu(), {
              placement: Placement.BottomRight,
              systemMaterial: this.menuMaterial,
            })
          }
          .width('100%')
          if (this.coreReady) {
            ServerStatusLine({ condition: this.serverCondition, onRefresh: () => { this.refreshPresence(); } })
          }
          Row({ space: 3 }) {
            this.filterButton($r('app.string.recent_tab'), 0)
            this.filterButton($r('app.string.favorites_tab'), 1)
            this.filterButton($r('app.string.discover_tab'), 2)
            this.filterButton($r('app.string.address_book_tab'), 3, 1.16)
            this.filterButton($r('app.string.accessible_devices_tab'), 4, 1.64)
          }
          .width('100%')
        }
        .width('100%')
        .padding({ left: 16, right: 16, top: this.compact ? 12 : 16, bottom: 10 })
        .alignItems(HorizontalAlign.Start)
      }

      if (this.deviceFilter === 2) {
        ListItem() {
          Button(this.discovering ? $r('app.string.discovery_running') : $r('app.string.discover_action'))
            .height(44)
            .margin({ left: 20, top: 12, bottom: 12 })
            .fontColor('#FFFFFF')
            .backgroundColor(ACCENT)
            .enabled(!this.discovering)
            .onClick(() => { this.discoverDevices(); })
        }
        if (this.discoveryError) {
          this.deviceListMessage($r('app.string.discovery_failed'))
        } else if (this.lanPeers.length === 0 && !this.discovering) {
          this.deviceListMessage(this.discovered ? $r('app.string.discovery_empty') : $r('app.string.discovery_hint'))
        }
      } else if (this.deviceFilter >= ADDRESS_BOOK_FILTER) {
        ListItem() {
          Row({ space: 10 }) {
            if (this.deviceFilter === ADDRESS_BOOK_FILTER && this.addressBooks.length > 0) {
              Select(this.addressBooks.map((book: AddressBook): SelectOption => ({
                value: book.name || $r('app.string.personal_address_book'),
              })))
                .selected(this.bookIndex)
                .value(this.addressBooks[this.bookIndex]?.name || $r('app.string.personal_address_book'))
                .layoutWeight(1)
                .height(44)
                .enabled(!this.directoryLoading)
                .onSelect((index: number) => {
                  if (index !== this.bookIndex) {
                    this.bookIndex = index;
                    this.refreshDirectory(false);
                  }
                })
            } else {
              Blank().layoutWeight(1)
            }
            Button({ type: ButtonType.Normal }) {
              SymbolGlyph($r('sys.symbol.arrow_counterclockwise'))
                .fontSize(19).fontColor([ACCENT_TEXT]).accessibilityLevel('no')
            }
            .id('device_directory_refresh')
            .width(44)
            .height(44)
            .padding(0)
            .borderRadius(8)
            .backgroundColor(GROUND)
            .accessibilityText($r('app.string.refresh'))
            .enabled(!this.directoryLoading)
            .onClick(() => { this.refreshDirectory(); })
          }
          .width('100%')
          .padding({ left: 16, right: 16, top: 10, bottom: 10 })
        }
        if (this.directoryLoading) {
          this.deviceListMessage($r('app.string.directory_loading'))
        } else if (this.directoryMessage) {
          this.deviceListMessage(this.directoryMessage)
        } else if (!this.directoryDevices.length) {
          this.deviceListMessage($r('app.string.directory_empty'))
        }
      } else if (this.deviceFilter === 0 && this.recent.length === 0) {
        this.deviceListMessage($r('app.string.recent_empty'))
      } else if (this.deviceFilter === 1 && this.favorites.length === 0) {
        this.deviceListMessage($r('app.string.favorites_empty'))
      }

      if (this.deviceView === 'grid') {
        ForEach(this.deviceCardRows(), (group: DirectoryPeer[]) => {
          ListItem() {
            Row({ space: 10 }) {
              ForEach(group, (device: DirectoryPeer) => {
                this.deviceCard(device, this.deviceFilter === 0)
              }, (device: DirectoryPeer) => device.id)
              ForEach(group.length === this.cardColumns ? [] :
                (this.cardColumns - group.length === 2 ? [0, 1] : [0]), (slot: number) => {
                Blank().layoutWeight(1)
              }, (slot: number) => String(slot))
            }
            .width('100%')
            .padding({ left: 14, right: 14, top: 10 })
          }
        }, (group: DirectoryPeer[]) => JSON.stringify(group.map((device: DirectoryPeer): string => device.id)))
      } else {
        ForEach(this.currentDevices(), (device: DirectoryPeer) => {
          this.deviceItem(device, this.deviceFilter === 0)
        }, (device: DirectoryPeer) => this.deviceFilter + '_' + device.id)
      }
    }
    .width('100%')
    .height('100%')
    .contentEndOffset(76)
    .edgeEffect(EdgeEffect.Spring, { alwaysEnabled: true })
    .scrollBar(BarState.Auto)
    .divider({ strokeWidth: this.deviceView === 'grid' ? 0 : 1, color: BORDER, startMargin: 20, endMargin: 20 })
    .backgroundColor($r('app.color.desk_surface'))
    .border({ width: 1, color: BORDER, radius: 16 })
    .clip(true)
    .onAreaChange((_old: Area, area: Area) => {
      this.cardColumns = Number(area.width) >= 610 ? 3 : 2;
    })
    .onScrollIndex((start: number) => { this.updateVisibleStatusPage(start); })
  }

  private tabItem(label: Resource, icon: Resource): BottomTabBarStyle {
    const symbol: TabBarSymbol = {
      normal: new SymbolGlyphModifier(icon).fontColor([MUTED]),
      selected: new SymbolGlyphModifier(icon).fontColor([ACCENT_TEXT]),
    };
    return BottomTabBarStyle.of(symbol, label).labelStyle({ selectedColor: ACCENT_TEXT, unselectedColor: MUTED });
  }

  @Builder
  connectionBody() {
    Scroll() {
      Column() {
        this.connectionForm()
      }
      .width('100%')
      .padding({ left: 20, right: 20, top: this.compact ? 16 : 22, bottom: 76 })
    }
    .align(Alignment.Top)
    .edgeEffect(EdgeEffect.Spring, { alwaysEnabled: true })
    .scrollBar(BarState.Auto)
    .width('100%')
    .height('100%')
    .linearGradient({
      direction: GradientDirection.Bottom,
      colors: [[$r('app.color.desk_surface'), 0.70], [$r('app.color.desk_tab_backdrop'), 1]],
    })
    .border({ width: 1, color: BORDER, radius: 16 })
    .clip(true)
  }

  @Builder
  homeTitle() {
    Row({ space: 10 }) {
      Image($r('app.media.desklink_icon'))
        .width(33)
        .height(33)
        .accessibilityLevel('no')
      Text($r('app.string.app_name'))
        .fontSize(20)
        .fontWeight(FontWeight.Medium)
        .fontColor($r('sys.color.font_primary'))
        .layoutWeight(1)
      Button(this.share.pendingCount > 0 ? $r('app.string.share_pending_short') :
        (this.share.sharing ? $r('app.string.share_active_short') : $r('app.string.share_screen_entry')),
        { type: ButtonType.Normal })
        .id('screen-share-entry')
        .height(44)
        .fontColor(ACCENT_TEXT)
        .backgroundColor(Color.Transparent)
        .enabled(this.coreReady)
        .defaultFocus(true)
        .onClick(() => {
          router.pushUrl({ url: 'pages/ScreenSharePage' }).catch((error: BusinessError) => {
            hilog.warn(LOG_DOMAIN, TAG, 'open screen sharing: %{public}d', error.code);
          });
        })
    }
    .width('100%')
    .constraintSize({ maxWidth: 776 })
    .padding({ left: 24, right: 20 })
    .height('100%')
  }

  @Builder
  mainTabs() {
    Tabs({ barPosition: BarPosition.End, index: this.section, controller: this.tabs }) {
      TabContent() {
        this.connectionBody()
      }
      .tabBar(this.tabItem($r('app.string.connect_tab'), $r('sys.symbol.display')))
      TabContent() {
        this.deviceDirectory()
      }
      .tabBar(this.tabItem($r('app.string.devices_tab'), $r('sys.symbol.square_grid_2x2')))
      TabContent() {
        SettingsPanel()
      }
      .tabBar(this.tabItem($r('app.string.settings'), $r('sys.symbol.slider_horizontal_2_1')))
    }
    .barMode(BarMode.Fixed)
    .barHeight(48)
    .vertical(false)
    .barOverlap(true)
    .barFloatingStyle({
      barWidth: { smallBarWidth: 224, mediumBarWidth: 240, largeBarWidth: 256 },
      barBottomMargin: 10,
      maskColor: $r('app.color.desk_tab_mask'),
      maskHeight: 54,
      systemMaterial: this.tabMaterial,
    })
    .margin({ bottom: 8 })
    .scrollable(false)
    .onChange((index: number) => {
      if (this.section === 1) {
        this.deviceScroller.closeAllSwipeActions();
        this.cancelDirectoryRequest();
        this.directoryDevices = [];
        this.addressBooks = [];
      }
      this.section = index;
      if (index === 1 && this.deviceFilter >= ADDRESS_BOOK_FILTER) {
        this.refreshDirectory();
      }
      if (index === 2) {
        this.presenceProbe?.cancel();
        this.presenceProbe = undefined;
      } else {
        this.refreshPresence();
      }
    })
    .width('100%')
    .constraintSize({ maxWidth: 760 })
    .height(LayoutPolicy.matchParent)
  }

  build() {
    Navigation() {
      Column() {
        this.mainTabs()
      }
      .width('100%')
      .height('100%')
      .padding({ left: 8, right: 8 })
    }
    .mode(NavigationMode.Stack)
    .titleMode(NavigationTitleMode.Mini)
    .hideBackButton(true)
    .title({ builder: this.homeTitle(), height: 56 }, {
      backgroundColor: GROUND,
      systemMaterial: NAVIGATION_MATERIAL,
    })
    .width('100%')
    .height('100%')
    .backgroundColor(GROUND)
    .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.BOTTOM])
    .bindSheet($$this.renameOpen, this.renameSheet(), {
      height: SheetSize.FIT_CONTENT,
      showClose: true,
      systemMaterial: this.sheetMaterial,
    })
    .onAreaChange((_old: Area, area: Area) => {
      const height = Number(area.height);
      if (height > 0) {
        this.compact = height < 495;
      }
    })
  }
}

class SessionParams {
  uuid: string = '';
  peerId: string = '';
  sessionKind: number = 0;
}
