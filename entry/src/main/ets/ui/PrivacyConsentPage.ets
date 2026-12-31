import { localized } from './models/Localized';

@Component
export struct PrivacyConsentPage {
  @Prop topSafeArea: number = 0;
  @Prop bottomSafeArea: number = 0;
  onAgree: () => void = () => {};
  onDecline: () => void = () => {};

  private bottomPadding(): number {
    const safe = Number.isFinite(this.bottomSafeArea) && this.bottomSafeArea > 0 ? this.bottomSafeArea : 0;
    return Math.max(20, safe + 16);
  }

  build() {
    Column() {
      Column({ space: 10 }) {
        Text($r('app.string.consent_title'))
          .fontSize(24).fontWeight(FontWeight.Medium).fontColor($r('app.color.orca_ink'))
        Text($r('app.string.consent_intro'))
          .fontSize(14).fontColor($r('app.color.orca_muted'))
      }.width('100%').alignItems(HorizontalAlign.Start).padding({ bottom: 12 })

      Scroll() {
        Text($r('app.string.consent_body'))
          .fontSize(14).lineHeight(22).fontColor($r('app.color.orca_ink')).width('100%')
      }
      .scrollBar(BarState.Off)
      .layoutWeight(1).width('100%').align(Alignment.Top)
      .padding(16).borderRadius(16).backgroundColor($r('app.color.orca_panel'))

      Row({ space: 12 }) {
        Button(localized($r('app.string.consent_decline')))
          .fontSize(15).fontColor($r('app.color.orca_ink')).backgroundColor($r('app.color.orca_list_surface'))
          .layoutWeight(1).constraintSize({ minHeight: 46 }).padding({ top: 6, bottom: 6 })
          .onClick(() => this.onDecline())
        Button(localized($r('app.string.consent_accept')))
          .fontSize(15).fontWeight(FontWeight.Medium).layoutWeight(1).constraintSize({ minHeight: 46 })
          .padding({ top: 6, bottom: 6 }).onClick(() => this.onAgree())
      }.width('100%').margin({ top: 16 })

      Text($r('app.string.consent_footer'))
        .fontSize(12).fontColor($r('app.color.orca_muted')).margin({ top: 10 })
    }
    .width('100%').height('100%').padding({ left: 20, right: 20, top: Math.max(32, this.topSafeArea), bottom: this.bottomPadding() })
    .backgroundColor($r('app.color.orca_background'))
  }
}
