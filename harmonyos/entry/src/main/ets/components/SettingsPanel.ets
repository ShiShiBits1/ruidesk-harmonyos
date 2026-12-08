import { bundleManager, common } from '@kit.AbilityKit';
import { AccountPanel } from './AccountPanel';
import { privacyManager } from '@kit.AppGalleryKit';
import { promptAction, router } from '@kit.ArkUI';
import { ffiGetOption, ffiGetServerId, ffiSetOption } from '../ohos_ffi';
import { applyLanguage, applyTheme, OPT_APP_LANGUAGE, OPT_APP_THEME } from '../model/AppAppearance';
import { OPT_CLIPBOARD_SYNC, OPT_DEFAULT_CODEC, OPT_DEFAULT_QUALITY, OPT_DEFAULT_VIEW_ONLY, OPT_DEFAULT_VIEW_SCALE,
         OPT_KEEP_SCREEN_ON, OPT_SHOW_REMOTE_CURSOR, sessionPreferenceEnabled } from '../model/SessionSettings';

const OPT_WEB_SOCKET = 'allow-websocket';
const OPT_INSECURE_TLS = 'allow-insecure-tls-fallback';
const OPT_DISABLE_UDP = 'disable-udp';
const INK = $r('app.color.desk_ink');
const MUTED = $r('app.color.desk_muted');
const ACCENT = $r('app.color.desk_accent');
const BORDER = $r('app.color.desk_border');
const UPSTREAM = 'https://github.com/rustdesk/rustdesk';
const CORE_SOURCE = 'https://github.com/ShiShiBits1/ruidesk-harmonyos/tree/v0.2.16';

class Choice {
  readonly key: string;
  readonly label: ResourceStr;

  constructor(key: string, label: ResourceStr) {
    this.key = key;
    this.label = label;
  }
}

function choiceIndex(choices: Choice[], value: string): number {
  return Math.max(0, choices.findIndex((item: Choice) => item.key === value));
}

enum SettingsSection {
  General,
  Security,
  Network,
  Display,
  Account,
  About,
}

interface SettingsCategory {
  id: SettingsSection;
  label: Resource;
}

@Component
struct SettingsChoiceRow {
  title: Resource = $r('app.string.settings_general');
  optionKey: string = '';
  choices: Choice[] = [];
  @Prop value: string = '';
  @Prop interactive: boolean = false;
  onChange: (key: string, value: string) => void = () => {};

  build() {
    Column({ space: 8 }) {
      Text(this.title).fontSize(14).fontColor(MUTED)
      Select(this.choices.map((item: Choice): SelectOption => ({ value: item.label })))
        .id(this.optionKey)
        .selected(choiceIndex(this.choices, this.value))
        .value(this.choices[choiceIndex(this.choices, this.value)].label)
        .controlSize(ControlSize.NORMAL)
        .font({ size: 16 })
        .fontColor(INK)
        .backgroundColor($r('app.color.desk_field'))
        .width('100%')
        .height(44)
        .enabled(this.interactive)
        .accessibilityDescription(this.title)
        .onSelect((index: number) => {
          if (index >= 0 && index < this.choices.length) {
            this.onChange(this.optionKey, this.choices[index].key);
          }
        })
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
    .padding({ left: 16, right: 16, top: 10, bottom: 12 })
  }
}

@Component
export struct SettingsPanel {
  @StorageProp('rustdeskCoreReady') coreReady: boolean = false;
  @State section: SettingsSection = SettingsSection.Network;
  @State wide: boolean = false;
  @State useWebSocket: boolean = false;
  @State insecureTls: boolean = false;
  @State disableUdp: boolean = false;
  @State keepScreenOn: boolean = true;
  @State showRemoteCursor: boolean = true;
  @State version: string = '';
  @State privacyPolicyUrl: string = '';
  @State localId: string = '';
  @State clipboardSync: boolean = true;
  @State theme: string = '';
  @State language: string = '';
  @State viewScale: string = '';
  @State quality: string = '';
  @State codec: string = '';
  @State viewOnly: string = '';
  private readonly themeChoices: Choice[] = [
    new Choice('system', $r('app.string.settings_system_default')),
    new Choice('light', $r('app.string.settings_theme_light')),
    new Choice('dark', $r('app.string.settings_theme_dark'))
  ];
  private readonly languageChoices: Choice[] = [
    new Choice('system', $r('app.string.settings_system_default')),
    new Choice('zh-Hans', '简体中文'),
    new Choice('en-US', 'English')
  ];
  private readonly scaleChoices: Choice[] = [
    new Choice('fit', $r('app.string.settings_display_fit')),
    new Choice('original', $r('app.string.settings_display_original'))
  ];
  private readonly qualityChoices: Choice[] = [
    new Choice('peer', $r('app.string.settings_device_preference')),
    new Choice('best', $r('app.string.quality_best')),
    new Choice('balanced', $r('app.string.quality_balanced')),
    new Choice('low', $r('app.string.quality_low'))
  ];
  private readonly codecChoices: Choice[] = [
    new Choice('peer', $r('app.string.settings_device_preference')),
    new Choice('auto', $r('app.string.codec_auto')),
    new Choice('vp8', 'VP8'),
    new Choice('vp9', 'VP9'),
    new Choice('h264', 'H.264'),
    new Choice('h265', 'H.265')
  ];
  private readonly viewOnlyChoices: Choice[] = [
    new Choice('peer', $r('app.string.settings_device_preference')),
    new Choice('N', $r('app.string.remote_control')),
    new Choice('Y', $r('app.string.settings_view_only'))
  ];
  private readonly categories: SettingsCategory[] = [
    { id: SettingsSection.General, label: $r('app.string.settings_general') },
    { id: SettingsSection.Security, label: $r('app.string.settings_security') },
    { id: SettingsSection.Network, label: $r('app.string.settings_network') },
    { id: SettingsSection.Display, label: $r('app.string.settings_display') },
    { id: SettingsSection.Account, label: $r('app.string.settings_account') },
    { id: SettingsSection.About, label: $r('app.string.settings_about') },
  ];

  aboutToAppear(): void {
    if (this.coreReady) {
      this.readOptions();
      this.localId = ffiGetServerId();
    }
    try {
      this.version = bundleManager.getBundleInfoForSelfSync(bundleManager.BundleFlag.GET_BUNDLE_INFO_DEFAULT)
        .versionName;
    } catch (_) {
      this.version = '';
    }
  }

  private readOptions(): void {
    this.useWebSocket = ffiGetOption(OPT_WEB_SOCKET) === 'Y';
    this.insecureTls = ffiGetOption(OPT_INSECURE_TLS) === 'Y';
    this.disableUdp = ffiGetOption(OPT_DISABLE_UDP) === 'Y';
    this.keepScreenOn = sessionPreferenceEnabled(OPT_KEEP_SCREEN_ON);
    this.showRemoteCursor = sessionPreferenceEnabled(OPT_SHOW_REMOTE_CURSOR);
    this.clipboardSync = sessionPreferenceEnabled(OPT_CLIPBOARD_SYNC);
    this.theme = ffiGetOption(OPT_APP_THEME);
    this.language = ffiGetOption(OPT_APP_LANGUAGE);
    this.viewScale = ffiGetOption(OPT_DEFAULT_VIEW_SCALE);
    this.quality = ffiGetOption(OPT_DEFAULT_QUALITY);
    this.codec = ffiGetOption(OPT_DEFAULT_CODEC);
    this.viewOnly = ffiGetOption(OPT_DEFAULT_VIEW_ONLY);
  }

  private updateOption(key: string, value: string): void {
    const previous = ffiGetOption(key);
    if (ffiSetOption(key, value) !== 0 || ffiGetOption(key) !== value) {
      promptAction.showToast({ message: $r('app.string.settings_save_failed') });
      this.readOptions();
      return;
    }
    try {
      const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
      if (key === OPT_APP_THEME) {
        applyTheme(context, value);
      } else if (key === OPT_APP_LANGUAGE) {
        applyLanguage(context, value);
      }
    } catch (_) {
      ffiSetOption(key, previous);
      promptAction.showToast({ message: $r('app.string.settings_save_failed') });
    }
    this.readOptions();
  }

  private openLink(url: string): void {
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
    context.openLink(url, { appLinkingOnly: false }).catch(() => {
      promptAction.showToast({ message: $r('app.string.settings_open_failed') });
    });
  }

  private loadPrivacyPolicyUrl(): void {
    try {
      const links = privacyManager.getAppPrivacyMgmtInfo().privacyInfo;
      const policy = links.find((link: privacyManager.AppPrivacyLink) =>
        link.type === privacyManager.AppPrivacyLinkType.PRIVACY_STATEMENT_LINK && link.url.startsWith('https://'));
      this.privacyPolicyUrl = policy?.url ?? '';
    } catch (_) {
      this.privacyPolicyUrl = '';
    }
  }

  private openPage(url: string): void {
    router.pushUrl({ url }).catch(() => {
      promptAction.showToast({ message: $r('app.string.settings_open_failed') });
    });
  }

  @Builder
  categoryButton(item: SettingsCategory) {
    Button(item.label, { type: ButtonType.Normal })
      .width(this.wide ? '100%' : undefined)
      .layoutWeight(this.wide ? 0 : 1)
      .height(48)
      .padding({ left: this.wide ? 14 : 2, right: this.wide ? 14 : 2 })
      .labelStyle({ maxLines: 1, overflow: TextOverflow.Ellipsis, minFontSize: 11, maxFontSize: 15 })
      .align(this.wide ? Alignment.Start : Alignment.Center)
      .borderRadius(10)
      .backgroundColor(this.section === item.id ? $r('app.color.desk_selected') : Color.Transparent)
      .fontColor(this.section === item.id ? ACCENT : INK)
      .fontWeight(this.section === item.id ? FontWeight.Medium : FontWeight.Regular)
      .accessibilitySelected(this.section === item.id)
      .onClick(() => {
        if (item.id === SettingsSection.About) {
          this.loadPrivacyPolicyUrl();
        }
        this.section = item.id;
      })
  }

  @Builder
  menuRow(label: Resource, detail: Resource, url: string, enabled: boolean, external: boolean = false) {
    Row({ space: 12 }) {
      this.rowLabel(label, detail)
      SymbolGlyph($r('sys.symbol.chevron_right'))
        .fontSize(15)
        .fontColor([MUTED])
        .accessibilityLevel('no')
    }
    .width('100%')
    .constraintSize({ minHeight: 64 })
    .padding({ left: 16, right: 16, top: 12, bottom: 12 })
    .enabled(enabled)
    .accessibilityGroup(true)
    .onClick(() => {
      if (external) {
        this.openLink(url);
      } else {
        this.openPage(url);
      }
    })
  }

  @Builder
  rowLabel(label: Resource, detail: ResourceStr) {
    Column({ space: 4 }) {
      Text(label).fontSize(16).fontColor(INK)
      Text(detail).fontSize(13).fontColor(MUTED)
    }
    .layoutWeight(1)
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  optionRow(label: Resource, detail: Resource, key: string, value: boolean) {
    Row({ space: 12 }) {
      this.rowLabel(label, detail)
      Toggle({ type: ToggleType.Switch, isOn: value })
        .selectedColor(ACCENT)
        .width(48)
        .height(28)
        .responseRegion({ x: 0, y: -8, width: 48, height: 44 })
        .enabled(this.coreReady)
        .accessibilityText(label)
        .onChange((on: boolean) => { this.updateOption(key, on ? 'Y' : 'N'); })
    }
    .width('100%')
    .constraintSize({ minHeight: 68 })
    .padding({ left: 16, right: 16, top: 10, bottom: 10 })
  }

  @Styles
  groupCard() {
    .width('100%')
    .backgroundColor($r('app.color.desk_surface'))
    .border({ width: 1, color: BORDER, radius: 14 })
  }

  @Builder
  groupTitle(title: Resource) {
    Text(title)
      .fontSize(16)
      .fontWeight(FontWeight.Medium)
      .fontColor(INK)
      .width('100%')
      .padding({ left: 16, top: 14, right: 16, bottom: 4 })
  }

  @Builder
  generalCards() {
    Column() {
      this.groupTitle($r('app.string.settings_service'))
      this.menuRow($r('app.string.share_screen_entry'), $r('app.string.settings_service_detail'),
        'pages/ScreenSharePage', this.coreReady)
    }.groupCard()
    Column() {
      this.groupTitle($r('app.string.settings_appearance'))
      SettingsChoiceRow({
        title: $r('app.string.settings_theme'),
        optionKey: OPT_APP_THEME,
        choices: this.themeChoices,
        value: this.theme,
        interactive: this.coreReady,
        onChange: (key: string, value: string): void => { this.updateOption(key, value); }
      })
      SettingsChoiceRow({
        title: $r('app.string.settings_language'),
        optionKey: OPT_APP_LANGUAGE,
        choices: this.languageChoices,
        value: this.language,
        interactive: this.coreReady,
        onChange: (key: string, value: string): void => { this.updateOption(key, value); }
      })
    }.groupCard()
    Column() {
      this.groupTitle($r('app.string.settings_session'))
      this.optionRow($r('app.string.settings_keep_screen_on'), $r('app.string.settings_keep_screen_on_detail'),
        OPT_KEEP_SCREEN_ON, this.keepScreenOn)
    }.groupCard()
  }

  @Builder
  securityCards() {
    Column() {
      this.groupTitle($r('app.string.settings_incoming'))
      this.menuRow($r('app.string.settings_share_permissions'), $r('app.string.settings_share_detail'),
        'pages/ScreenSharePage', this.coreReady)
      if (this.localId.length > 0) {
        this.rowDivider()
        Row() {
          Text($r('app.string.settings_local_device_id')).fontSize(16).fontColor(INK).layoutWeight(1)
          Text(this.localId).fontSize(15).fontColor(MUTED).copyOption(CopyOptions.LocalDevice)
        }.width('100%').padding(16)
      }
    }.groupCard()
    Column() {
      this.groupTitle($r('app.string.settings_outgoing'))
      this.optionRow($r('app.string.settings_clipboard'), $r('app.string.settings_clipboard_detail'),
        OPT_CLIPBOARD_SYNC, this.clipboardSync)
    }.groupCard()
  }

  @Builder
  displayCards() {
    Column() {
      this.groupTitle($r('app.string.settings_new_session_display'))
      SettingsChoiceRow({
        title: $r('app.string.settings_display_scale'),
        optionKey: OPT_DEFAULT_VIEW_SCALE,
        choices: this.scaleChoices,
        value: this.viewScale,
        interactive: this.coreReady,
        onChange: (key: string, value: string): void => { this.updateOption(key, value); }
      })
      SettingsChoiceRow({
        title: $r('app.string.settings_display_quality'),
        optionKey: OPT_DEFAULT_QUALITY,
        choices: this.qualityChoices,
        value: this.quality,
        interactive: this.coreReady,
        onChange: (key: string, value: string): void => { this.updateOption(key, value); }
      })
      SettingsChoiceRow({
        title: $r('app.string.settings_display_codec'),
        optionKey: OPT_DEFAULT_CODEC,
        choices: this.codecChoices,
        value: this.codec,
        interactive: this.coreReady,
        onChange: (key: string, value: string): void => { this.updateOption(key, value); }
      })
      SettingsChoiceRow({
        title: $r('app.string.settings_display_interaction'),
        optionKey: OPT_DEFAULT_VIEW_ONLY,
        choices: this.viewOnlyChoices,
        value: this.viewOnly,
        interactive: this.coreReady,
        onChange: (key: string, value: string): void => { this.updateOption(key, value); }
      })
    }.groupCard()
    Column() {
      this.optionRow($r('app.string.settings_show_cursor'), $r('app.string.settings_show_cursor_detail'),
        OPT_SHOW_REMOTE_CURSOR, this.showRemoteCursor)
    }.groupCard()
  }

  @Builder
  networkRows() {
    this.menuRow($r('app.string.settings_server'), $r('app.string.settings_server_detail'),
      'pages/ServerSettingsPage', this.coreReady)
    this.rowDivider()
    Row() {
      this.rowLabel($r('app.string.settings_proxy'), $r('app.string.settings_proxy_unavailable'))
    }
    .width('100%')
    .constraintSize({ minHeight: 64 })
    .padding({ left: 16, right: 16, top: 12, bottom: 12 })
    this.rowDivider()
    this.optionRow($r('app.string.settings_websocket'), $r('app.string.settings_websocket_detail'),
      OPT_WEB_SOCKET, this.useWebSocket)
    this.rowDivider()
    this.optionRow($r('app.string.settings_insecure_tls'), $r('app.string.settings_insecure_tls_detail'),
      OPT_INSECURE_TLS, this.insecureTls)
    this.rowDivider()
    this.optionRow($r('app.string.settings_disable_udp'), $r('app.string.settings_disable_udp_detail'),
      OPT_DISABLE_UDP, this.disableUdp)
  }

  @Builder
  rowDivider() {
    Divider().color(BORDER).margin({ left: 16, right: 16 })
  }

  @Builder
  aboutCards() {
    Column() {
      Row({ space: 12 }) {
        Image($r('app.media.desklink_icon')).width(44).height(44).accessibilityLevel('no')
        this.rowLabel($r('app.string.app_name'), $r('app.string.settings_core_license'))
      }
      .width('100%')
      .padding(16)
      if (this.version.length > 0) {
        this.rowDivider()
        Row() {
          Text($r('app.string.settings_version')).fontSize(16).fontColor(INK).layoutWeight(1)
          Text(this.version).fontSize(15).fontColor(MUTED)
        }.width('100%').padding(16)
      }
      this.rowDivider()
      this.menuRow($r('app.string.settings_privacy_policy'), this.privacyPolicyUrl.length > 0 ?
        $r('app.string.settings_privacy_policy_detail') : $r('app.string.settings_privacy_policy_unavailable'),
        this.privacyPolicyUrl, this.privacyPolicyUrl.length > 0, true)
    }.groupCard()
    Column() {
      this.groupTitle($r('app.string.settings_development'))
      Text($r('app.string.settings_development_detail'))
        .fontSize(14)
        .fontColor(MUTED)
        .lineHeight(22)
        .width('100%')
        .padding({ left: 16, right: 16, top: 6, bottom: 12 })
      this.rowDivider()
      this.menuRow($r('app.string.settings_upstream'), $r('app.string.settings_upstream_detail'), UPSTREAM, true, true)
      this.rowDivider()
      this.menuRow($r('app.string.settings_core_source'), $r('app.string.settings_core_source_detail'), CORE_SOURCE,
        true, true)
      this.rowDivider()
      this.menuRow($r('app.string.settings_license'), $r('app.string.settings_license_detail'), 'pages/LicensePage',
        true)
    }.groupCard()
  }

  @Builder
  settingsContent() {
    Scroll() {
      Column({ space: 12 }) {
        Text(this.categories[this.section].label)
          .fontSize(23)
          .fontWeight(FontWeight.Medium)
          .fontColor(INK)
          .accessibilityGroup(true)
        if (!this.coreReady && this.section !== SettingsSection.About) {
          Text($r('app.string.core_unavailable')).fontSize(13).fontColor($r('app.color.desk_warning'))
        }
        if (this.section === SettingsSection.General) {
          this.generalCards()
        } else if (this.section === SettingsSection.Security) {
          this.securityCards()
        } else if (this.section === SettingsSection.Network) {
          Column() { this.networkRows() }.groupCard()
        } else if (this.section === SettingsSection.Display) {
          this.displayCards()
        } else if (this.section === SettingsSection.Account) {
          if (this.coreReady) {
            Column() { AccountPanel() }.groupCard()
          }
        } else {
          this.aboutCards()
        }
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)
      .padding({ left: this.wide ? 20 : 12, right: 12, top: this.wide ? 14 : 12, bottom: 76 })
    }
    .align(Alignment.Top)
    .edgeEffect(EdgeEffect.Spring, { alwaysEnabled: true })
    .scrollBar(BarState.Auto)
    .layoutWeight(1)
  }

  build() {
    Column() {
      if (this.wide) {
        Row() {
          Scroll() {
            Column({ space: 4 }) {
              ForEach(this.categories, (item: SettingsCategory) => {
                this.categoryButton(item)
              }, (item: SettingsCategory) => String(item.id))
            }
            .width('100%')
            .padding({ left: 8, right: 8, top: 8, bottom: 70 })
          }
          .width(142)
          .height('100%')
          .align(Alignment.Top)
          .edgeEffect(EdgeEffect.Spring)
          .scrollBar(BarState.Off)
          this.settingsContent()
        }
        .width('100%')
        .height('100%')
      } else {
        Row({ space: 2 }) {
          ForEach(this.categories, (item: SettingsCategory) => {
            this.categoryButton(item)
          }, (item: SettingsCategory) => String(item.id))
        }
        .width('100%')
        .padding({ left: 8, right: 8, top: 6 })
        this.settingsContent()
      }
    }
    .width('100%')
    .height('100%')
    .onAreaChange((_oldArea: Area, area: Area) => {
      this.wide = Number(area.width) >= 600;
    })
  }
}
