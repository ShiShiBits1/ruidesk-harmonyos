export enum Presence {
  Unknown,
  Online,
  Offline,
  OnLan,
}

export enum ServerCondition {
  Checking,
  Responding,
  NoResponse,
}

@Component
export struct PresenceIndicator {
  @Prop presence: Presence = Presence.Unknown;

  private label(): Resource {
    switch (this.presence) {
      case Presence.Online:
        return $r('app.string.device_online');
      case Presence.Offline:
        return $r('app.string.device_offline');
      case Presence.OnLan:
        return $r('app.string.device_online_lan');
      default:
        return $r('app.string.device_status_unknown');
    }
  }

  private color(): ResourceColor {
    if (this.presence === Presence.Online || this.presence === Presence.OnLan) {
      return $r('app.color.desk_success');
    }
    return this.presence === Presence.Offline ? $r('app.color.desk_danger') : $r('app.color.desk_muted');
  }

  build() {
    Row({ space: 4 }) {
      Circle({ width: 6, height: 6 }).fill(this.color()).accessibilityLevel('no')
      Text(this.label()).fontSize(12).fontColor(this.color()).maxLines(1)
    }
  }
}

@Component
export struct ServerStatusLine {
  @Prop condition: ServerCondition = ServerCondition.Checking;
  onRefresh: () => void = () => {};

  private label(): Resource {
    if (this.condition === ServerCondition.Responding) {
      return $r('app.string.id_server_responding');
    }
    return this.condition === ServerCondition.NoResponse ? $r('app.string.id_server_no_response') :
      $r('app.string.id_server_checking');
  }

  private color(): ResourceColor {
    if (this.condition === ServerCondition.Responding) {
      return $r('app.color.desk_success');
    }
    return this.condition === ServerCondition.NoResponse ? $r('app.color.desk_danger') : $r('app.color.desk_muted');
  }

  build() {
    Row({ space: 8 }) {
      Circle({ width: 7, height: 7 }).fill(this.color()).accessibilityLevel('no')
      Text(this.label())
        .id('id_server_status')
        .fontSize(13)
        .fontColor(this.color())
        .layoutWeight(1)
      Button({ type: ButtonType.Normal }) {
        SymbolGlyph($r('sys.symbol.arrow_counterclockwise'))
          .fontSize(17).fontColor([$r('app.color.desk_accent')]).accessibilityLevel('no')
      }
      .id('id_server_refresh')
      .width(44)
      .height(44)
      .padding(0)
      .borderRadius(8)
      .backgroundColor(Color.Transparent)
      .accessibilityText($r('app.string.refresh_rendezvous_status'))
      .onClick(this.onRefresh)
    }
    .width('100%')
    .padding({ left: 12, right: 2 })
    .borderRadius(10)
    .backgroundColor($r('app.color.desk_soft'))
  }
}
