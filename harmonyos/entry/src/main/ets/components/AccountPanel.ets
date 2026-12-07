import { AccountApi, AccountApiError, AccountIdentity, AccountLoginRequest, AccountUser, accountIdentity,
  configuredAccountApiServer } from '../model/AccountApi';
import { AccountSession, clearAccountSession, getAccountSession, saveAccountSession } from '../model/AccountSession';

const INK = $r('app.color.desk_ink');
const MUTED = $r('app.color.desk_muted');
const ACCENT_TEXT = $r('app.color.desk_accent');
const ACCENT = '#1B6C80';
const BORDER = $r('app.color.desk_border');

@Component
export struct AccountPanel {
  @State server: string = '';
  @State username: string = '';
  @State password: string = '';
  @State code: string = '';
  @State challenge: string = '';
  @State remember: boolean = true;
  @State busy: boolean = false;
  @State hasSession: boolean = false;
  @State user: AccountUser = new AccountUser();
  @State status: Resource | undefined = undefined;
  private api: AccountApi = new AccountApi();
  private identity: AccountIdentity | undefined = undefined;
  private session: AccountSession | undefined = undefined;
  private challengeSecret: string | undefined = undefined;
  private disposed: boolean = false;

  aboutToAppear(): void {
    this.disposed = false;
    this.server = configuredAccountApiServer();
    if (!this.server) {
      this.status = $r('app.string.account_invalid_server');
      return;
    }
    try {
      this.identity = accountIdentity();
    } catch (_) {
      this.status = $r('app.string.account_device_unavailable');
      return;
    }
    try {
      this.session = getAccountSession(this.server, this.identity);
      this.hasSession = this.session !== undefined;
      if (this.hasSession) {
        this.refresh();
      }
    } catch (_) {
      this.status = $r('app.string.account_storage_error');
    }
  }

  aboutToDisappear(): void {
    this.disposed = true;
    this.api.cancel();
    this.password = '';
    this.code = '';
    this.challengeSecret = undefined;
  }

  private errorMessage(error: Object): Resource {
    if (error instanceof AccountApiError) {
      if (error.status === 400 || error.status === 401 || error.status === 403 || error.status === 200) {
        return this.challenge ? $r('app.string.account_code_rejected') : $r('app.string.account_login_rejected');
      }
      if (error.status === 429) {
        return $r('app.string.account_rate_limit');
      }
      return $r('app.string.account_response_error');
    }
    return $r('app.string.account_connection_error');
  }

  private resetChallenge(): void {
    this.challenge = '';
    this.code = '';
    this.challengeSecret = undefined;
    this.status = undefined;
  }

  private async submit(): Promise<void> {
    const identity = this.identity;
    if (this.busy || !identity || !this.server ||
      (this.challenge ? !this.code.trim() : !this.username.trim() || !this.password)) {
      return;
    }
    const input = new AccountLoginRequest();
    input.id = identity.id;
    input.uuid = identity.uuid;
    input.username = this.username.trim();
    input.autoLogin = this.remember;
    if (this.challenge) {
      input.type = 'email_code';
      input.secret = this.challengeSecret;
      input.verificationCode = this.code.trim();
      if (this.challenge === 'tfa_check') {
        input.tfaCode = input.verificationCode;
      }
    } else {
      input.password = this.password;
    }
    this.busy = true;
    this.status = undefined;
    try {
      const reply = await this.api.login(this.server, input);
      if (this.disposed) {
        return;
      }
      if (reply.challenge) {
        this.password = '';
        this.code = '';
        this.challenge = reply.challenge;
        this.challengeSecret = reply.secret;
        this.username = reply.user.name || input.username;
        return;
      }
      const user = reply.user.name ? reply.user : await this.api.currentUser(this.server, identity, reply.token);
      if (this.disposed) {
        return;
      }
      const session = new AccountSession();
      session.id = identity.id;
      session.uuid = identity.uuid;
      session.server = this.server;
      session.token = reply.token;
      this.session = session;
      this.hasSession = true;
      this.user = user;
      this.password = '';
      this.resetChallenge();
      try {
        saveAccountSession(session, this.remember);
      } catch (_) {
        this.status = $r('app.string.account_storage_error');
      }
    } catch (error) {
      if (!this.disposed) {
        this.status = this.errorMessage(error as Object);
      }
    } finally {
      this.busy = false;
    }
  }

  private async refresh(): Promise<void> {
    const session = this.session;
    const identity = this.identity;
    if (this.busy || !session || !identity) {
      return;
    }
    this.busy = true;
    this.status = undefined;
    try {
      const user = await this.api.currentUser(session.server, identity, session.token);
      if (!this.disposed) {
        this.user = user;
      }
    } catch (error) {
      if (this.disposed) {
        return;
      }
      const expired = error instanceof AccountApiError &&
        (error.status === 400 || error.status === 401 || error.status === 403);
      if (expired) {
        try {
          clearAccountSession();
          this.session = undefined;
          this.hasSession = false;
          this.user = new AccountUser();
          this.status = $r('app.string.account_session_expired');
        } catch (_) {
          this.status = $r('app.string.account_storage_error');
        }
      } else {
        this.status = $r('app.string.account_verify_error');
      }
    } finally {
      this.busy = false;
    }
  }

  private async logout(): Promise<void> {
    const session = this.session;
    const identity = this.identity;
    if (this.busy || !session || !identity) {
      return;
    }
    try {
      clearAccountSession();
    } catch (_) {
      this.status = $r('app.string.account_storage_error');
      return;
    }
    this.session = undefined;
    this.hasSession = false;
    this.user = new AccountUser();
    this.busy = true;
    try {
      await this.api.logout(session.server, identity, session.token);
      if (!this.disposed) {
        this.status = undefined;
      }
    } catch (_) {
      if (!this.disposed) {
        this.status = $r('app.string.account_logout_local');
      }
    } finally {
      this.busy = false;
    }
  }

  @Builder
  field(label: Resource, value: string, kind: InputType, update: (text: string) => void) {
    Column({ space: 6 }) {
      Text(label).fontColor(INK).fontSize(14).fontWeight(FontWeight.Medium)
      TextInput({ placeholder: label, text: value })
        .type(kind)
        .height(46)
        .fontColor(INK)
        .backgroundColor($r('app.color.desk_field'))
        .border({ width: 1, color: BORDER, radius: 8 })
        .enabled(!this.busy)
        .accessibilityText(label)
        .onChange(update)
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }

  build() {
    Column({ space: 14 }) {
      Column({ space: 4 }) {
        Text($r('app.string.account_api_server')).fontSize(13).fontColor(MUTED)
        Text(this.server || $r('app.string.account_api_unavailable')).fontSize(16).fontColor(INK).copyOption(CopyOptions.LocalDevice)
        Text($r('app.string.account_api_hint')).fontSize(13).fontColor(MUTED)
        if (this.server.startsWith('http:') && !this.hasSession) {
          Text($r('app.string.account_http_hint')).fontSize(13).fontColor($r('app.color.desk_warning'))
        }
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)
      Divider().color(BORDER)

      if (this.hasSession) {
        if (this.user.name) {
          Text(this.user.displayName || this.user.name).fontSize(20).fontColor(INK).fontWeight(FontWeight.Medium)
          if (this.user.displayName && this.user.displayName !== this.user.name) {
            Text('@' + this.user.name).fontSize(14).fontColor(MUTED)
          }
        } else if (!this.busy) {
          Button($r('app.string.account_retry'), { buttonStyle: ButtonStyleMode.TEXTUAL })
            .height(44)
            .onClick(() => { this.refresh(); })
        }
        Button($r('app.string.account_logout'), { buttonStyle: ButtonStyleMode.NORMAL })
          .height(44)
          .enabled(!this.busy)
          .onClick(() => { this.logout(); })
      } else {
        if (this.challenge) {
          this.field(this.challenge === 'tfa_check' ? $r('app.string.account_tfa') : $r('app.string.account_email_code'),
            this.code, InputType.Normal, (value: string) => { this.code = value; })
        } else {
          this.field($r('app.string.account_username'), this.username, InputType.Normal,
            (value: string) => { this.username = value; })
          this.field($r('app.string.account_password'), this.password, InputType.Password,
            (value: string) => { this.password = value; })
          Row() {
            Text($r('app.string.account_remember')).fontSize(14).fontColor(INK).layoutWeight(1)
            Toggle({ type: ToggleType.Switch, isOn: this.remember })
              .width(48).height(28).selectedColor(ACCENT_TEXT)
              .responseRegion({ x: 0, y: -8, width: 48, height: 44 })
              .accessibilityText($r('app.string.account_remember'))
              .enabled(!this.busy)
              .onChange((checked: boolean) => { this.remember = checked; })
          }
          .width('100%')
          .height(44)
        }
        Button(this.challenge ? $r('app.string.account_verify') : $r('app.string.account_login'))
          .backgroundColor(ACCENT).fontColor('#FFFFFF')
          .height(46).width('100%')
          .enabled(!this.busy && this.identity !== undefined &&
            (this.challenge ? this.code.trim().length > 0 : this.username.trim().length > 0 && this.password.length > 0))
          .onClick(() => { this.submit(); })
        if (this.challenge) {
          Button($r('app.string.cancel'), { buttonStyle: ButtonStyleMode.TEXTUAL })
            .width('100%').height(44)
            .enabled(!this.busy)
            .onClick(() => { this.resetChallenge(); })
        }
      }
      if (this.busy) {
        LoadingProgress().width(26).height(26).color(ACCENT)
      }
      if (this.status) {
        Text(this.status).fontSize(14).fontColor('#914326')
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
    .padding(16)
  }
}
