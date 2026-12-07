const INK = $r('app.color.desk_ink');
const MUTED = $r('app.color.desk_muted');
const ACCENT_TEXT = $r('app.color.desk_accent');
const ACCENT = '#1B6C80';

@Component
export struct RenameDeviceDialog {
  peerId: string = '';
  initialName: string = '';
  onSave: (name: string) => boolean = () => false;
  onClose: () => void = () => {};
  @State name: string = '';
  @State saveFailed: boolean = false;

  aboutToAppear(): void {
    this.name = this.initialName;
  }

  private submit(): void {
    if (this.onSave(this.name.trim())) {
      this.onClose();
    } else {
      this.saveFailed = true;
    }
  }

  build() {
    Column({ space: 12 }) {
      Text($r('app.string.rename_device'))
        .fontSize(20)
        .fontWeight(FontWeight.Medium)
        .fontColor(INK)
      Text(this.peerId)
        .fontSize(14)
        .fontFamily('monospace')
        .fontColor(MUTED)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
      TextInput({ text: this.name, placeholder: $r('app.string.device_name_placeholder') })
        .id('rename_device_input')
        .width('100%')
        .height(48)
        .maxLength(48)
        .enterKeyType(EnterKeyType.Done)
        .fontColor(INK)
        .backgroundColor($r('app.color.desk_field'))
        .borderRadius(10)
        .accessibilityText($r('app.string.device_name_placeholder'))
        .onChange((text: string) => {
          this.name = text;
          this.saveFailed = false;
        })
        .onSubmit(() => { this.submit(); })
      Text(this.saveFailed ? $r('app.string.settings_save_failed') : $r('app.string.device_name_reset_hint'))
        .fontSize(13)
        .fontColor(this.saveFailed ? '#A72B30' : MUTED)
      Row({ space: 10 }) {
        Button($r('app.string.cancel'), { buttonStyle: ButtonStyleMode.NORMAL })
          .layoutWeight(1)
          .height(44)
          .fontColor(INK)
          .backgroundColor($r('app.color.desk_soft'))
          .onClick(() => { this.onClose(); })
        Button($r('app.string.save'))
          .layoutWeight(1)
          .height(44)
          .fontColor('#FFFFFF')
          .backgroundColor(ACCENT)
          .onClick(() => { this.submit(); })
      }
      .width('100%')
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
    .padding(20)
  }
}
