import { common } from '@kit.AbilityKit';
import { OrcaClientService } from '../app/OrcaClientService';
import { copyName, fileCapability, nameCollision, requiresReselection, safeFileName } from '../rpc/FileOperations';
import { RpcError } from '../rpc/RpcConnection';
import { ConnectionState } from '../session/HostSession';
import { actionFocus } from './Chrome';
import { localized } from './models/Localized';
import { GroupedCard, GroupedDivider } from './primitives/GroupedCard';
import { RADIUS } from './theme/Theme';
import { UiIcon } from './IconControls';
import { chooseUpload, shareDocument, uploadDocument } from './WorkspaceTransfer';

function actionLabel(action: string): string {
  switch (action) {
    case 'file': return localized($r('app.string.fm_file'));
    case 'folder': return localized($r('app.string.fm_folder'));
    case 'rename': return localized($r('app.string.fm_rename'));
    case 'copy': return localized($r('app.string.fm_copy'));
    case 'upload': return localized($r('app.string.fm_upload'));
    case 'delete': return localized($r('app.string.action_delete'));
    case 'share': return localized($r('app.string.fm_share'));
    default: return localized($r('app.string.fm_save'));
  }
}

function fileProblem(error: Error, action: string): string {
  if (error instanceof RpcError) {
    switch (error.code) {
      case 'missing': return localized($r('app.string.fm_missing'));
      case 'changed': return localized($r('app.string.fm_changed'));
      case 'not-utf8': return localized($r('app.string.fm_encoding'));
      case 'source_changed': return localized($r('app.string.fm_source_changed'));
      case 'invalid_path': return localized($r('app.string.fm_invalid'));
      case 'too_large': return localized($r('app.string.fm_limit'));
      case 'method_not_found':
      case 'unknown_method': return localized($r('app.string.fm_upgrade'));
    }
    if (action !== 'delete' && nameCollision(error)) {
      return localized($r('app.string.fm_exists'));
    }
  }
  return action === 'share' ? localized($r('app.string.fm_share_failed')) : localized($r('app.string.fm_failed'));
}

@Component
export struct WorkspaceFileAction {
  @Require service?: OrcaClientService = undefined;
  @Prop hostId: string = '';
  @Prop treeId: string = '';
  @Prop epoch: number = 0;
  @Prop online: boolean = false;
  @Prop caps: string[] = [];
  @Prop initial: string = '';
  @Prop folder: string = '';
  @Prop source: string = '';
  @Prop directory: boolean = false;
  @Prop baseline: string = '';
  sameWorkspace: (action: string) => boolean = () => false;
  guard: (check: () => boolean) => void = () => {};
  finish: (refresh: boolean) => void = () => {};
  @State private action: string = '';
  @State private name: string = '';
  @State private draft: string = '';
  @State private busy: boolean = false;
  @State private problem: string = '';
  @State private percent: number = 0;
  @State private reselect: boolean = false;
  private uri = '';
  private owner = '';
  private tree = '';
  private visible = false;
  private started = 0;

  aboutToAppear(): void {
    this.visible = true;
    this.owner = this.hostId;
    this.tree = this.treeId;
    this.started = this.epoch;
    this.action = this.initial;
    this.draft = this.baseline;
    this.guard(() => this.canDismiss());
    if (this.action === 'upload') this.select();
    if (this.action === 'share') this.choose('share');
  }

  aboutToDisappear(): void {
    this.visible = false;
    this.guard(() => true);
  }

  private current(epoch: number): boolean {
    const host = this.service!.getHostSnapshot(this.owner);
    return this.visible && this.sameWorkspace(this.action) && this.online && this.hostId === this.owner && this.treeId === this.tree &&
      host?.state === ConnectionState.Connected && host.connectionEpoch === epoch && this.epoch === epoch;
  }

  private canDismiss(): boolean {
    if (this.busy) return false;
    if (this.action !== 'edit' || this.draft === this.baseline) return true;
    const pending = this.draft;
    this.getUIContext().showAlertDialog({ title: localized($r('app.string.fm_unsaved')), message: this.source,
      primaryButton: { value: localized($r('app.string.action_cancel')), action: () => {} },
      secondaryButton: { value: localized($r('app.string.fm_discard')), fontColor: $r('app.color.orca_danger'),
        action: () => { if (this.visible && !this.busy && this.draft === pending) this.finish(true); } } });
    return false;
  }

  private async select(): Promise<void> {
    this.busy = true;
    try {
      const item = await chooseUpload(this.getUIContext().getHostContext() as common.UIAbilityContext);
      if (!this.visible) return;
      if (!item || !this.current(this.started)) {
        this.finish(false);
        return;
      }
      this.uri = item.uri;
      this.name = item.name;
    } catch {
      this.problem = localized($r('app.string.fm_pick_failed'));
    } finally {
      this.busy = false;
    }
  }

  private choose(action: string): void {
    this.action = action;
    this.name = action === 'copy' ? copyName(this.source) : this.source;
    if (action === 'share') this.submit();
  }

  private async submit(): Promise<void> {
    const epoch = this.epoch;
    const action = this.action;
    const active = (): boolean => this.current(epoch);
    if (this.busy || this.reselect || !active() || (action !== 'edit' && epoch !== this.started)) return;
    const submitted = this.draft;
    const name = action === 'edit' ? this.source : this.name;
    if (!safeFileName(name)) {
      this.problem = localized($r('app.string.fm_invalid'));
      return;
    }
    const path = this.folder ? this.folder + '/' + name : name;
    this.busy = true;
    this.problem = '';
    this.percent = 0;
    try {
      const files = this.service!.rpcFor(this.owner).workspace.files('id:' + this.tree, epoch, this.caps, active);
      if (action === 'edit') {
        await files.save(path, this.baseline, submitted);
      } else if (action === 'upload') {
        await uploadDocument(files, this.uri, path, value => this.percent = value);
      } else if (action === 'share') {
        await shareDocument(this.getUIContext().getHostContext() as common.UIAbilityContext, files, path, active);
      } else {
        await files.mutate(action, this.folder, name, this.source, this.directory);
      }
      if (active() && this.draft === submitted) {
        this.finish(action !== 'share');
      } else if (this.visible && action === 'edit') {
        this.problem = localized($r('app.string.fm_failed'));
      }
    } catch (error) {
      if (this.visible) {
        this.problem = fileProblem(error as Error, action);
        this.reselect = requiresReselection(action, error as Error);
        if (action === 'upload' && nameCollision(error as Error)) this.name = copyName(name);
      }
    } finally {
      this.busy = false;
    }
  }

  @Builder
  option(kind: string) {
    Button({ type: ButtonType.Normal }) {
      Row({ space: 8 }) {
        Text(actionLabel(kind))
          .fontSize(15)
          .fontColor(kind === 'delete' ? $r('app.color.orca_danger') : $r('app.color.orca_ink'))
          .layoutWeight(1)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }.width('100%').padding({ left: 14, right: 12 })
    }
    .width('100%')
    .constraintSize({ minHeight: 48 })
    .borderRadius(RADIUS.control)
    .backgroundColor(kind === 'delete' ? $r('app.color.orca_danger_surface') : Color.Transparent)
    .focusBox(actionFocus())
    .enabled(!this.busy)
    .onClick(() => this.choose(kind))
  }

  build() {
    Column({ space: 12 }) {
      Text((this.folder ? this.folder + '/' : '') + this.source || localized($r('app.string.tool_root')))
        .fontColor($r('app.color.orca_ink')).wordBreak(WordBreak.BREAK_ALL)
        .maxLines(this.action === 'edit' ? 2 : 4096).textOverflow({ overflow: TextOverflow.Ellipsis })
      if (this.action === 'menu') {
        GroupedCard({ onSheet: true }) {
          Column() {
            if (fileCapability(this.caps, 'rename')) {
              this.option('rename')
              if (!this.directory) {
                GroupedDivider({ insetStart: 14 })
                this.option('copy')
              }
              GroupedDivider({ insetStart: 14 })
              this.option('delete')
            }
            if (!this.directory) {
              if (fileCapability(this.caps, 'rename')) {
                GroupedDivider({ insetStart: 14 })
              }
              this.option('share')
            }
          }.width('100%')
        }
      } else if (this.action === 'edit') {
        // Keep both controls ahead of the scrollable editor even in a height-limited sheet.
        Row({ space: 8 }) {
          Button(localized($r('app.string.action_cancel')), { type: ButtonType.Normal }).layoutWeight(1).height(44)
            .borderRadius(RADIUS.control).backgroundColor(Color.Transparent)
            .fontColor($r('app.color.orca_accent')).enabled(!this.busy)
            .focusBox(actionFocus())
            .onClick(() => { if (this.canDismiss()) this.finish(false); })
          Button(actionLabel('edit')).layoutWeight(1).height(44)
            .borderRadius(RADIUS.control).backgroundColor($r('app.color.orca_primary'))
            .fontColor($r('app.color.orca_on_primary'))
            .enabled(!this.busy && this.online && this.draft !== this.baseline && fileCapability(this.caps, 'edit'))
            .focusBox(actionFocus(true))
            .onClick(() => this.submit())
        }.width('100%').height(44)
        if (this.draft !== this.baseline) {
          Text($r('app.string.fm_unsaved')).fontColor($r('app.color.orca_muted')).maxLines(2)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
      } else if (this.action === 'delete') {
        GroupedCard({ onSheet: true, contentPadding: 14 }) {
          Text(this.directory ? $r('app.string.fm_recursive') : $r('app.string.fm_delete'))
            .fontColor($r('app.color.orca_danger')).fontSize(14).lineHeight('21fp').width('100%')
        }
      } else if (this.action !== 'share') {
        TextInput({ text: this.name, placeholder: localized($r('app.string.fm_name')) })
          .height(48).width('100%')
          .fontSize(16).fontColor($r('app.color.orca_ink'))
          .placeholderColor($r('app.color.orca_muted'))
          .padding({ left: 14, right: 14 })
          .border({ width: 0.5, color: $r('app.color.orca_border_subtle') })
          .borderRadius(RADIUS.control)
          .backgroundColor($r('app.color.orca_raised'))
          .focusBox(actionFocus())
          .enabled(!this.busy && !this.reselect).onChange(value => this.name = value)
      }
      if (this.problem) {
        Text(this.problem).fontColor($r('app.color.orca_danger')).maxLines(2)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      if (this.busy) {
        Row({ space: 8 }) {
          Text(localized($r('app.string.fm_wait')) + (this.action === 'upload' ? ' ' + this.percent + '%' : ''))
            .fontColor($r('app.color.orca_muted'))
          if (this.action === 'upload') {
            UiIcon({ glyph: $r('app.media.ui_progress_ring'), iconSize: 16, tint: $r('app.color.orca_muted') })
          }
        }.width('100%')
      } else if (this.action !== 'edit' && this.started !== this.epoch) {
        Text($r('app.string.fm_reopen')).fontColor($r('app.color.orca_muted'))
      } else if (this.action === 'edit' && !fileCapability(this.caps, 'edit')) {
        Text($r('app.string.fm_upgrade')).fontColor($r('app.color.orca_muted'))
      }
      if (this.action === 'edit') {
        TextArea({ text: this.draft }).barState(BarState.Off).width('100%').layoutWeight(1)
          .fontFamily('monospace').fontSize(14).enabled(!this.busy)
          .onChange(value => this.draft = value)
      } else if (this.action !== 'menu' && this.action !== 'share') {
        Row({ space: 8 }) {
          Button(localized($r('app.string.action_cancel')), { type: ButtonType.Normal }).layoutWeight(1).height(44)
            .borderRadius(RADIUS.control).backgroundColor(Color.Transparent)
            .fontColor($r('app.color.orca_accent')).enabled(!this.busy)
            .focusBox(actionFocus())
            .onClick(() => { if (this.canDismiss()) this.finish(false); })
          if (!this.reselect) {
            Button(actionLabel(this.action), { type: ButtonType.Normal }).layoutWeight(1).height(44)
              .borderRadius(RADIUS.control)
              .backgroundColor(this.action === 'delete' ? $r('app.color.orca_danger_surface') : $r('app.color.orca_primary'))
              .fontColor(this.action === 'delete' ? $r('app.color.orca_danger') : $r('app.color.orca_on_primary'))
              .enabled(!this.busy && this.online && this.started === this.epoch && (this.action !== 'upload' || !!this.uri))
              .focusBox(actionFocus(this.action !== 'delete'))
              .onClick(() => this.submit())
          }
        }.width('100%')
      }
    }.width('100%').layoutWeight(this.action === 'edit' ? 1 : 0).alignItems(HorizontalAlign.Start)
  }
}
