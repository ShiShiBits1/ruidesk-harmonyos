import { router } from '@kit.ArkUI';
import { util } from '@kit.ArkTS';

@Entry
@Component
struct LicensePage {
  @State license: string = '';

  aboutToAppear(): void {
    try {
      const bytes = getContext(this).resourceManager.getRawFileContentSync('rustdesk-agpl-3.0.txt');
      this.license = util.TextDecoder.create('utf-8').decodeToString(bytes);
    } catch (_) {
      this.license = '';
    }
  }

  build() {
    Column() {
      Row({ space: 8 }) {
        Button({ type: ButtonType.Circle }) {
          SymbolGlyph($r('sys.symbol.chevron_left')).fontSize(18).fontColor([$r('app.color.desk_ink')])
        }
        .width(44)
        .height(44)
        .backgroundColor(Color.Transparent)
        .accessibilityText($r('app.string.back'))
        .onClick(() => router.back())
        Text($r('app.string.settings_license'))
          .fontSize(22)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.desk_ink'))
          .layoutWeight(1)
      }.width('100%').padding({ left: 8, right: 16, top: 8, bottom: 8 })
      Scroll() {
        Text(this.license.length > 0 ? this.license : $r('app.string.settings_open_failed'))
          .fontSize(14)
          .fontColor($r('app.color.desk_ink'))
          .lineHeight(21)
          .copyOption(CopyOptions.LocalDevice)
          .width('100%')
          .padding({ left: 16, right: 16, bottom: 20 })
      }.width('100%').layoutWeight(1).align(Alignment.Top).edgeEffect(EdgeEffect.Spring)
    }.width('100%').height('100%').backgroundColor($r('app.color.desk_surface'))
    .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.BOTTOM])
  }
}
