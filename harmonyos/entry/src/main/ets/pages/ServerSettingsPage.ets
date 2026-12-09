import { promptAction, router } from '@kit.ArkUI';
import { pasteboard } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { NAVIGATION_MATERIAL } from '../components/NavigationMaterial';
import { ffiGetOption, ffiSetOption } from '../ohos_ffi';
import { ServerProfile } from '../model/ServerProfile';

const LOG_DOMAIN = 0x5253;
const TAG = 'DeskLinkServerSettings';
const GROUND = $r('app.color.desk_ground');
const INK = $r('app.color.desk_ink');
const MUTED = $r('app.color.desk_muted');
const ACCENT_TEXT = $r('app.color.desk_accent');
const ACCENT = '#1B6C80';
const BORDER = $r('app.color.desk_border');

// Config option keys consumed by the Rust connection path (see
// docs/harmonyos-migration/ohos-controller-ffi.md).
const OPT_ID_SERVER = 'custom-rendezvous-server';
const OPT_RELAY_SERVER = 'relay-server';
const OPT_API_SERVER = 'api-server';
const OPT_KEY = 'key';

@Component
struct ServerSettingField {
  label: Resource = $r('app.string.id_server');
  hint: Resource = $r('app.string.id_server_hint');
  @Link value: string;

  build() {
    Column({ space: 7 }) {
      Text(this.label).fontSize(14).fontColor(INK).fontWeight(FontWeight.Medium)
      TextInput({ placeholder: this.hint, text: this.value })
        .enableKeyboardOnFocus(false)
        .height(46)
        .width('100%')
        .fontColor(INK)
        .backgroundColor($r('app.color.desk_field'))
        .border({ width: 1, color: BORDER, radius: 8 })
        .accessibilityText(this.label)
        .onChange((value: string) => { this.value = value; })
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }
}

@Entry
@Component
struct ServerSettingsPage {
  @StorageProp('rustdeskCoreReady') coreReady: boolean = false;
  @State settingsError: Resource | undefined = undefined;
  @State setIdServer: string = '';
  @State setRelayServer: string = '';
  @State setApiServer: string = '';
  @State setKey: string = '';

  aboutToAppear(): void {
    if (this.coreReady) {
      this.loadSettings();
    }
  }

  private loadSettings(): void {
    this.setIdServer = ffiGetOption(OPT_ID_SERVER);
    this.setRelayServer = ffiGetOption(OPT_RELAY_SERVER);
    this.setApiServer = ffiGetOption(OPT_API_SERVER);
    this.setKey = ffiGetOption(OPT_KEY);
    this.settingsError = undefined;
  }

  private serverDraft(): ServerProfile {
    const profile = new ServerProfile();
    profile.host = this.setIdServer.trim().replace(/：/g, ':');
    profile.relay = this.setRelayServer.trim().replace(/：/g, ':');
    profile.api = this.setApiServer.trim().replace(/：/g, ':');
    const key = this.setKey.trim();
    profile.key = /^[A-Za-z0-9+/]{43}$/.test(key) ? key + '=' : key;
    return profile;
  }

  private saveSettings(): void {
    const keys = [OPT_ID_SERVER, OPT_RELAY_SERVER, OPT_API_SERVER, OPT_KEY];
    const before = keys.map((key: string): string => ffiGetOption(key));
    const draft = this.serverDraft();
    if (!this.validateProfile(draft)) {
      return;
    }
    const values = [draft.host, draft.relay, draft.api, draft.key];
    for (let i = 0; i < keys.length; i++) {
      if (ffiSetOption(keys[i], values[i]) !== 0) {
        for (let applied = 0; applied < i; applied++) {
          if (ffiSetOption(keys[applied], before[applied]) !== 0) {
            hilog.error(LOG_DOMAIN, TAG, 'could not restore server setting %{public}s', keys[applied]);
          }
        }
        this.settingsError = $r('app.string.settings_save_failed');
        return;
      }
    }
    this.loadSettings();
    promptAction.showToast({ message: $r('app.string.settings_saved'), duration: 2000 });
  }

  private validateProfile(profile: ServerProfile): boolean {
    const hasInvalidEndpoint = [profile.host, profile.relay].some((endpoint: string): boolean => {
      if (!endpoint) {
        return false;
      }
      // A missing colon commonly produces a hostname such as example.com21116.
      return /\s|[/?#@]/.test(endpoint) || /\.[a-z]+(?:21116|21117)$/i.test(endpoint) ||
        (endpoint.startsWith('[') ? !/^\[[0-9a-f:.]+\](?::\d{1,5})?$/i.test(endpoint) :
          !/^[a-zA-Z0-9._-]+(?::\d{1,5})?$/.test(endpoint) && !/^[0-9a-f:]+$/i.test(endpoint));
    });
    if (hasInvalidEndpoint) {
      this.settingsError = $r('app.string.server_address_invalid');
      return false;
    }
    if (profile.key && !/^[A-Za-z0-9+/]{43}=$/.test(profile.key)) {
      this.settingsError = $r('app.string.server_key_invalid');
      return false;
    }
    this.settingsError = undefined;
    return true;
  }

  private async importServerProfile(): Promise<void> {
    try {
      const data = await pasteboard.getSystemPasteboard().getData();
      const profile = ServerProfile.decode(data.getPrimaryText());
      if (!profile) {
        this.settingsError = $r('app.string.server_import_invalid');
        return;
      }
      if (profile.isEmpty()) {
        this.settingsError = $r('app.string.server_import_empty');
        return;
      }
      this.setIdServer = profile.host;
      this.setRelayServer = profile.relay;
      this.setApiServer = profile.api;
      this.setKey = profile.key;
      this.settingsError = undefined;
      promptAction.showToast({ message: $r('app.string.server_import_review'), duration: 2400 });
    } catch (_) {
      this.settingsError = $r('app.string.server_import_invalid');
    }
  }

  private exportServerProfile(): void {
    const draft = this.serverDraft();
    if (draft.isEmpty()) {
      this.settingsError = $r('app.string.server_export_empty');
      return;
    }
    if (!this.validateProfile(draft)) {
      return;
    }
    try {
      const data = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, draft.encode());
      pasteboard.getSystemPasteboard().setDataSync(data);
      promptAction.showToast({ message: $r('app.string.server_export_copied'), duration: 2000 });
    } catch (_) {
      this.settingsError = $r('app.string.server_export_failed');
    }
  }

  @Builder
  serverSettings() {
    Column({ space: 16 }) {
      Text($r('app.string.network_settings_hint')).fontSize(14).fontColor(MUTED)
      ServerSettingField({
        label: $r('app.string.id_server'),
        hint: $r('app.string.id_server_hint'),
        value: this.$setIdServer,
      })
      ServerSettingField({
        label: $r('app.string.relay_server'),
        hint: $r('app.string.relay_server_hint'),
        value: this.$setRelayServer,
      })
      ServerSettingField({
        label: $r('app.string.api_server'),
        hint: $r('app.string.api_server_hint'),
        value: this.$setApiServer,
      })
      ServerSettingField({
        label: $r('app.string.server_key'),
        hint: $r('app.string.server_key_hint'),
        value: this.$setKey,
      })
      if (this.settingsError) {
        Text(this.settingsError).fontSize(13).fontColor('#A72B30')
      }
      Row({ space: 12 }) {
        PasteButton({ icon: PasteIconStyle.LINES, text: PasteDescription.PASTE })
          .height(44)
          .onClick((_event: ClickEvent, result: PasteButtonOnClickResult) => {
            if (result === PasteButtonOnClickResult.SUCCESS) {
              this.importServerProfile();
            }
          })
        Button($r('app.string.server_export_label'), { type: ButtonType.Normal })
          .height(44)
          .fontColor(ACCENT_TEXT)
          .backgroundColor(GROUND)
          .onClick(() => { this.exportServerProfile(); })
      }
      .width('100%')
      Button($r('app.string.save'))
        .width('100%')
        .height(48)
        .borderRadius(8)
        .backgroundColor(ACCENT)
        .fontColor('#FFFFFF')
        .enabled(this.coreReady)
        .onClick(() => { this.saveSettings(); })
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }

  build() {
    Navigation() {
      Column() {
        this.panel()
      }
      .width('100%')
      .height('100%')
    }
    .mode(NavigationMode.Stack)
    .titleMode(NavigationTitleMode.Mini)
    .hideBackButton(true)
    .title({ builder: this.serverTitle(), height: 56 }, {
      backgroundColor: GROUND,
      systemMaterial: NAVIGATION_MATERIAL,
    })
    .width('100%')
    .height('100%')
    .backgroundColor(GROUND)
    .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.BOTTOM])
  }

  @Builder
  serverTitle() {
    Row({ space: 8 }) {
      Button({ type: ButtonType.Circle }) {
        SymbolGlyph($r('sys.symbol.chevron_left')).fontSize(20).fontColor([$r('sys.color.font_primary')])
      }
      .width(48)
      .height(48)
      .backgroundColor(Color.Transparent)
      .accessibilityText($r('app.string.settings_back'))
      .onClick(() => router.back())
      Text($r('app.string.settings_server'))
        .fontSize(20)
        .fontWeight(FontWeight.Medium)
        .fontColor($r('sys.color.font_primary'))
        .layoutWeight(1)
    }
    .width('100%')
    .constraintSize({ maxWidth: 640 })
    .height('100%')
    .padding({ left: 12, right: 24 })
  }

  @Builder
  panel() {
    Column() {
      Scroll() {
        this.serverSettings()
      }
      .align(Alignment.Top)
      .edgeEffect(EdgeEffect.Spring, { alwaysEnabled: true })
      .scrollBar(BarState.Auto)
      .width('100%')
      .layoutWeight(1)
      .padding({ left: 20, right: 20, top: 22, bottom: 24 })
      .backgroundColor($r('app.color.desk_surface'))
      .border({ width: 1, color: BORDER, radius: 16 })
      .clip(true)
    }
    .width('100%')
    .constraintSize({ maxWidth: 640 })
    .height('100%')
    .padding({ left: 8, right: 8, bottom: 8 })
  }
}
