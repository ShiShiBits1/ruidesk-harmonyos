import { promptAction, router } from '@kit.ArkUI';
import { BusinessError, pasteboard } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { NAVIGATION_MATERIAL } from '../components/NavigationMaterial';
import { ScreenShareState, Viewer, screenShareSession } from '../model/ScreenShareSession';

const LOG_DOMAIN = 0x5253;
const TAG = 'DeskLinkShare';

@Entry
@Component
struct ScreenSharePage {
  @StorageProp('screenShareState') share: ScreenShareState = new ScreenShareState();

  private copyId(): void {
    try {
      const data = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, this.share.deviceId);
      pasteboard.getSystemPasteboard().setDataSync(data);
      promptAction.showToast({ message: $r('app.string.copied'), duration: 1800 });
    } catch (error) {
      hilog.warn(LOG_DOMAIN, TAG, 'copy share ID: %{public}d', (error as BusinessError).code);
    }
  }

  build() {
    Navigation() {
      Scroll() {
        Column({ space: 16 }) {
          Text(this.share.status).fontSize(15).fontColor($r('app.color.desk_muted'))
          if (this.share.sharing) {
            Row({ space: 12 }) {
              Text(this.share.deviceId)
                .fontFamily('monospace')
                .fontSize(26)
                .minFontSize(16)
                .maxFontSize(26)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .fontColor($r('app.color.desk_ink'))
                .layoutWeight(1)
              Button($r('app.string.copy_share_id')).height(44).onClick(() => { this.copyId(); })
            }
            .width('100%')
          }
          Button(this.share.sharing || this.share.starting ? $r('app.string.share_stop') : $r('app.string.share_start'))
            .height(48)
            .width('100%')
            .backgroundColor(this.share.sharing || this.share.starting ? '#9D2832' : '#1B6C80')
            .onClick(() => {
              if (this.share.sharing || this.share.starting) { screenShareSession.stop(); } else { screenShareSession.start(); }
            })
          if (this.share.sharing) {
            Text($r('app.string.share_continue_on_home')).fontSize(13).fontColor($r('app.color.desk_muted'))
          }
          if (this.share.sharing || !this.share.controlAvailable) {
            Text(this.share.controlAvailable ? $r('app.string.share_control_hint') : $r('app.string.share_control_unavailable'))
              .fontSize(13)
              .fontColor($r('app.color.desk_muted'))
          }
          ForEach(this.share.viewers, (viewer: Viewer) => {
            Column({ space: 10 }) {
              Column({ space: 3 }) {
                Text(viewer.name || String(viewer.id))
                  .fontSize(16)
                  .fontColor($r('app.color.desk_ink'))
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                Text(viewer.approved
                  ? (this.share.controlledViewers.includes(viewer.id) ? $r('app.string.share_control_active')
                    : $r('app.string.share_viewing'))
                  : $r('app.string.share_request_pending'))
                  .fontSize(13)
                  .fontColor($r('app.color.desk_muted'))
              }.width('100%').alignItems(HorizontalAlign.Start)
              Row({ space: 8 }) {
                if (viewer.approved) {
                  if (this.share.controlAvailable) {
                    Button(this.share.controlledViewers.includes(viewer.id) ? $r('app.string.share_control_stop')
                      : (this.share.requestingControlFor === viewer.id ? $r('app.string.share_control_waiting')
                        : $r('app.string.share_control_allow')))
                      .id('share-viewer-control')
                      .layoutWeight(1)
                      .height(44)
                      .enabled(this.share.requestingControlFor === 0 && !this.share.rotatingCapture)
                      .onClick(() => { screenShareSession.changeViewerControl(viewer.id); })
                  }
                  Button($r('app.string.share_disconnect'))
                    .height(44)
                    .onClick(() => { screenShareSession.closeViewer(viewer.id); })
                } else {
                  Button($r('app.string.share_reject'))
                    .height(44)
                    .onClick(() => { screenShareSession.closeViewer(viewer.id); })
                  Button($r('app.string.share_accept'))
                    .layoutWeight(1)
                    .height(44)
                    .enabled(!this.share.rotatingCapture)
                    .onClick(() => { screenShareSession.acceptViewer(viewer.id); })
                }
              }.width('100%')
            }
            .width('100%')
            .padding(12)
            .backgroundColor($r('app.color.desk_soft'))
            .borderRadius(12)
          }, (viewer: Viewer) => viewer.id + (viewer.approved ? ':viewing' : ':pending'))
        }
        .width('100%')
        .constraintSize({ maxWidth: 720 })
        .padding(20)
        .alignItems(HorizontalAlign.Start)
      }
      .align(Alignment.Top)
      .edgeEffect(EdgeEffect.Spring, { alwaysEnabled: true })
      .width('100%')
      .height('100%')
    }
    .title($r('app.string.share_screen_entry'), { systemMaterial: NAVIGATION_MATERIAL })
    .mode(NavigationMode.Stack)
    .titleMode(NavigationTitleMode.Mini)
    .backButtonIcon($r('sys.symbol.chevron_left'))
    .menus([{ value: $r('app.string.back_home'), action: () => router.back() }])
    .width('100%')
    .height('100%')
    .backgroundColor($r('app.color.desk_surface'))
    .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.BOTTOM])
  }
}
