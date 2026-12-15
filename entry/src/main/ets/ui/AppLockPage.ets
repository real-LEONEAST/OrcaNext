import { AppLock } from '../security/AppLock';
import { localized } from './models/Localized';

@Component
export struct AppLockPage {
  @Require appLock?: AppLock = undefined;
  onUnlocked: () => void = () => {};
  @State private busy: boolean = false;
  @State private failed: boolean = false;

  aboutToAppear(): void {
    this.requestUnlock();
  }

  private requestUnlock(): void {
    if (this.busy || !this.appLock) {
      return;
    }
    this.busy = true;
    this.failed = false;
    this.appLock.unlock().then((passed: boolean) => {
      this.busy = false;
      if (passed) {
        this.onUnlocked();
      } else {
        this.failed = true;
      }
    }).catch(() => {
      this.busy = false;
      this.failed = true;
    });
  }

  build() {
    Column({ space: 14 }) {
      Stack() {
        SymbolGlyph($r('sys.symbol.lock')).fontSize(30).fontColor([$r('app.color.orca_ink')])
      }.width(68).height(68).borderRadius(20).backgroundColor($r('app.color.orca_panel'))
      Text($r('app.string.lock_title')).fontSize(21).fontWeight(FontWeight.Medium).fontColor($r('app.color.orca_ink'))
      Text(this.failed ? localized($r('app.string.lock_failed')) : localized($r('app.string.lock_hint')))
        .fontSize(14).fontColor(this.failed ? $r('app.color.orca_danger') : $r('app.color.orca_muted'))
        .textAlign(TextAlign.Center).constraintSize({ maxWidth: 300 })
      Button(this.busy ? localized($r('app.string.lock_verifying')) : localized($r('app.string.lock_unlock')))
        .fontSize(15).fontWeight(FontWeight.Medium).height(46).width(180)
        .enabled(!this.busy).margin({ top: 6 }).onClick(() => this.requestUnlock())
    }
    .width('100%').height('100%').justifyContent(FlexAlign.Center)
    .backgroundColor($r('app.color.orca_background'))
  }
}
