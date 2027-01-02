import { OrcaClientService } from '../app/OrcaClientService';
import type { Worktree } from '../rpc/RuntimeRpc';
import {
  CheckAnnotation, CheckJob, DirectoryEntry, FilePreview, GitChange, GitCommit, GitDiff, GitStatus, PrCheck,
  PrCheckDetails, PullRequest, WorkspaceRpc, workspacePath
} from '../rpc/WorkspaceRpc';
import { RpcError } from '../rpc/RpcConnection';
import { editablePreview, fileCapability, safeFilePath, validEntry } from '../rpc/FileOperations';
import { WorkspaceFileAction } from './WorkspaceFileAction';
import { DiffText } from './ChatMarkdown';
import { Notice, actionFocus } from './Chrome';
import { IconButton, UiIcon } from './IconControls';
import { t } from './models/Localizer';
import { DIVIDER_INSET_TEXT, GroupedCard, GroupedDivider } from './primitives/GroupedCard';
import { SegmentOption, SegmentedControl } from './primitives/SegmentedControl';
import { RADIUS } from './theme/Theme';
import { TABULAR_NUMS_FEATURE } from './theme/Typography';
import { localized } from './models/Localized';
import { friendlyError } from './models/Presentation';
import { workspaceDiff } from './models/WorkspaceDiff';

function changeLabel(change: GitChange): string {
  if (change.conflictStatus === 'unresolved') {
    return localized($r('app.string.tool_conflict'));
  }
  return change.area === 'staged' ? localized($r('app.string.tool_staged')) :
    change.area === 'untracked' ? localized($r('app.string.tool_untracked')) :
      change.area === 'unstaged' ? localized($r('app.string.tool_unstaged')) : change.status;
}

function checkLabel(check: PrCheck): string {
  switch (check.conclusion || check.status) {
    case 'success': return localized($r('app.string.pr_success'));
    case 'failure': return localized($r('app.string.pr_failure'));
    case 'queued': return localized($r('app.string.pr_queued'));
    case 'in_progress': return localized($r('app.string.pr_running'));
    case 'action_required': return localized($r('app.string.pr_action'));
    case 'skipped': return localized($r('app.string.pr_skipped'));
    case 'cancelled': return localized($r('app.string.pr_cancelled'));
    case 'timed_out': return localized($r('app.string.pr_timeout'));
    default: return check.conclusion || check.status;
  }
}

@Component
export struct WorkspaceTools {
  @Require service?: OrcaClientService = undefined;
  @Require tree?: Worktree = undefined;
  @Prop hostId: string = '';
  @Prop initialMode: string = 'files';
  @Prop caps: string[] = [];
  guard: (check: () => boolean) => void = () => {};
  @State private operation: string = '';
  @State private target: string = '';
  @State private directory: boolean = false;
  @State private linked: boolean = false;
  private owner = '';
  private treeId = '';
  @Prop requestedDiff: string = '';
  @Prop canReference: boolean = false;
  @Prop @Watch('connectionChanged') online: boolean = false;
  @Prop @Watch('connectionChanged') epoch: number = 0;
  onReference: (path: string) => void = () => {};

  @State private mode: string = 'files';
  @State private loading: boolean = false;
  @State private problem: string = '';
  @State private hint: string = '';
  @State private folder: string = '';
  @State private path: string = '';
  @State private entries: DirectoryEntry[] = [];
  @State private directoryEpoch: number = -1;
  @State private moreEntries: boolean = false;
  @State private file?: FilePreview = undefined;
  @State private query: string = '';
  @State private searching: boolean = false;
  @State private matches: string[] = [];
  @State private status?: GitStatus = undefined;
  @State private commits: GitCommit[] = [];
  @State private historyMore: boolean = false;
  @State private commit?: GitCommit = undefined;
  @State private changes: GitChange[] = [];
  @State private diff?: GitDiff = undefined;
  @State private patch?: string = undefined;
  @State private oldSide: boolean = false;
  @State private pr?: PullRequest = undefined;
  @State private checks: PrCheck[] = [];
  @State private detail?: PrCheckDetails = undefined;
  private activeChange?: GitChange;
  private visible = false;
  private generation = 0;
  private lastEpoch = 0;

  aboutToAppear(): void {
    this.visible = true;
    this.owner = this.hostId;
    this.treeId = this.tree!.id;
    this.mode = this.initialMode;
    this.lastEpoch = this.epoch;
    if (this.requestedDiff && this.mode === 'git') {
      this.path = this.requestedDiff;
      this.openDiff(this.requestedDiff);
    } else if (this.requestedDiff && this.mode === 'files') {
      const cut = this.requestedDiff.lastIndexOf('/');
      this.folder = cut > 0 ? this.requestedDiff.slice(0, cut) : '';
      this.preview(this.requestedDiff);
    } else {
      this.load();
    }
  }

  aboutToDisappear(): void {
    this.visible = false;
    this.generation++;
  }

  private selector(): string {
    return 'id:' + this.tree!.id;
  }

  private repo(): string {
    return 'id:' + this.tree!.repoId;
  }

  private connectionChanged(): void {
    this.directoryEpoch = -1;
    if (this.operation) {
      this.lastEpoch = this.epoch;
      this.generation++;
      this.loading = false;
      return;
    }
    if (!this.online) {
      this.generation++;
      this.loading = false;
    } else if (this.visible && this.lastEpoch !== this.epoch) {
      this.lastEpoch = this.epoch;
      if (this.mode === 'files' && this.path) {
        this.preview(this.path);
      } else if (this.mode === 'git' && this.path) {
        this.openDiff(this.path, this.activeChange);
      } else {
        this.load();
      }
    }
  }

  private async read(job: (rpc: WorkspaceRpc, current: () => boolean) => Promise<void>): Promise<void> {
    if (!this.online || !this.visible) {
      return;
    }
    const generation = ++this.generation;
    const epoch = this.epoch;
    const current = (): boolean => this.visible && this.generation === generation && this.online &&
      this.epoch === epoch && this.owner === this.hostId && this.treeId === this.tree?.id;
    this.loading = true;
    this.problem = '';
    this.hint = '';
    try {
      await job(this.service!.rpcFor(this.hostId).workspace, current);
    } catch (error) {
      if (current()) {
        if (error instanceof RpcError && error.code === 'binary_file') {
          this.hint = localized($r('app.string.tool_binary'));
        } else {
          this.problem = friendlyError(error as Error, localized($r('app.string.tool_read_failed')));
        }
      }
    } finally {
      if (current()) {
        this.loading = false;
      }
    }
  }

  private load(more: boolean = false, force: boolean = false): void {
    switch (this.mode) {
      case 'files':
        if (!more) {
          this.directoryEpoch = -1;
          this.entries = [];
          this.moreEntries = false;
        }
        this.read(async (rpc, current) => {
          const after = more ? this.entries[this.entries.length - 1] : undefined;
          const listing = await rpc.readDir(this.selector(), this.folder, after);
          if (current()) {
            const rows = listing.entries.filter(row => !!row && validEntry(row.name, row.isDirectory, row.isSymlink) &&
              !!workspacePath(row.name));
            this.directoryEpoch = this.epoch;
            const previous = more ? this.entries : [];
            this.entries = previous.concat(rows.filter(row => !previous.some(old => old.name === row.name)));
            this.moreEntries = listing.hasMore && rows.length > 0;
          }
        });
        break;
      case 'git':
        this.read(async (rpc, current) => {
          const status = await rpc.gitStatus(this.selector());
          if (current()) {
            this.status = status;
            if (status.readError) {
              this.problem = localized($r('app.string.tool_git_partial'));
            }
          }
        });
        break;
      case 'history':
        this.read(async (rpc, current) => {
          const offset = more ? this.commits.length : 0;
          const history = await rpc.gitHistory(this.selector(), offset);
          if (current()) {
            const previous = more ? this.commits : [];
            this.commits = previous.concat(history.items.filter(item => !previous.some(old => old.id === item.id)));
            this.historyMore = history.hasMore === true && history.items.length > 0 &&
              (!more || history.skip === offset);
          }
        });
        break;
      case 'pr':
        this.loadPr(force);
        break;
    }
  }

  private switchMode(mode: string): void {
    this.mode = mode;
    this.path = '';
    this.diff = undefined;
    this.file = undefined;
    this.detail = undefined;
    this.commit = undefined;
    this.searching = false;
    this.load();
  }

  private goFolder(folder: string): void {
    this.folder = folder;
    this.path = '';
    this.searching = false;
    this.entries = [];
    this.load();
  }

  private openRow(row: DirectoryEntry): void {
    if (row.isSymlink && row.isDirectory) {
      this.hint = localized($r('app.string.fm_link'));
      return;
    }
    this.linked = !!row.isSymlink;
    const path = this.folder ? this.folder + '/' + row.name : row.name;
    if (row.isDirectory) {
      this.goFolder(path);
    } else {
      this.preview(path);
    }
  }

  private search(): void {
    const query = this.query.trim();
    if (!query) {
      this.searching = false;
      return;
    }
    this.path = '';
    this.searching = true;
    this.matches = [];
    this.read(async (rpc, current) => {
      const matches = await rpc.searchFiles(this.selector(), query);
      if (current() && query === this.query.trim()) {
        this.matches = matches;
      }
    });
  }

  private preview(path: string): void {
    this.path = path;
    this.file = undefined;
    this.read(async (rpc, current) => {
      const file = await rpc.readFile(this.selector(), path);
      if (current()) {
        this.file = file;
      }
    });
  }

  private reference(): void {
    const path = this.path;
    this.read(async (rpc, current) => {
      const exists = await rpc.fileExists(this.selector(), path);
      if (current() && exists) {
        this.onReference(path);
      } else if (current()) {
        this.problem = localized($r('app.string.tool_file_not_found'));
      }
    });
  }

  private loadCommit(commit: GitCommit): void {
    this.commit = commit;
    this.changes = [];
    this.read(async (rpc, current) => {
      const data = await rpc.commitChanges(this.selector(), commit);
      if (current()) {
        this.changes = data.entries;
      }
    });
  }

  private openDiff(path: string, change?: GitChange): void {
    this.path = path;
    this.activeChange = change;
    this.diff = undefined;
    this.patch = undefined;
    this.oldSide = false;
    const commit = this.commit;
    this.read(async (rpc, current) => {
      const diff = commit && change ? await rpc.commitDiff(this.selector(), commit, change) :
        await rpc.gitDiff(this.selector(), path, change?.area === 'staged', change?.oldPath, change ? undefined : true);
      if (current()) {
        this.diff = diff;
        if (diff.kind === 'text' && diff.originalContent !== undefined && diff.modifiedContent !== undefined) {
          this.patch = workspaceDiff(diff.originalContent, diff.modifiedContent);
        }
      }
    });
  }

  private loadPr(force: boolean): void {
    this.pr = undefined;
    this.checks = [];
    this.detail = undefined;
    this.read(async (rpc, current) => {
      const slug = await rpc.githubRepo(this.repo());
      if (!current()) {
        return;
      }
      if (!slug?.owner || !slug.repo) {
        this.hint = localized($r('app.string.tool_no_github'));
        return;
      }
      const git = await rpc.gitStatus(this.selector());
      const branch = (git.branch ?? this.tree!.branch ?? '').replace(/^refs\/heads\//, '');
      if (!current()) {
        return;
      }
      if (!branch || branch === 'HEAD') {
        this.hint = localized($r('app.string.tool_no_branches'));
        return;
      }
      const link = this.tree!.linkedPR;
      const linkedId = typeof link === 'number' ? link : link?.number;
      const pr = await rpc.pullRequest(this.repo(), branch, git.head,
        linkedId && linkedId > 0 ? linkedId : undefined, force);
      if (!current()) {
        return;
      }
      this.pr = pr;
      if (!pr) {
        this.hint = localized($r('app.string.tool_no_pr'));
      } else if (!pr.headSha) {
        this.hint = localized($r('app.string.tool_no_head'));
      } else {
        const checks = await rpc.pullRequestChecks(this.repo(), pr, force);
        if (current()) {
          this.checks = checks.filter(check => !check.observedHeadSha ||
            check.observedHeadSha.toLowerCase() === pr.headSha?.toLowerCase());
          if (checks.length !== this.checks.length) {
            this.hint = localized($r('app.string.tool_other_commit'));
          } else if (!checks.length) {
            this.hint = localized($r('app.string.tool_no_checks'));
          }
        }
      }
    });
  }

  private openCheck(check: PrCheck): void {
    const pr = this.pr;
    if (!pr || !(check.checkRunId || check.workflowRunId)) {
      return;
    }
    this.read(async (rpc, current) => {
      const detail = await rpc.pullRequestCheck(this.repo(), pr, check);
      if (current() && detail) {
        this.detail = detail;
      } else if (current()) {
        this.hint = localized($r('app.string.tool_no_details'));
      }
    });
  }

  private backFromFile(): void {
    this.path = '';
    this.activeChange = undefined;
    this.diff = undefined;
    this.file = undefined;
    this.problem = '';
    if (this.mode === 'files') {
      this.generation++;
      this.loading = false;
      if (!this.searching && this.directoryEpoch !== this.epoch) this.load();
    } else if (this.mode === 'git' && !this.status) {
      this.load();
    }
  }

  private startAction(kind: string, source: string = '', directory: boolean = false): void {
    if (!this.online || this.loading || this.operation || this.owner !== this.hostId || this.treeId !== this.tree?.id) return;
    this.problem = '';
    this.hint = '';
    if (!this.path && (this.directoryEpoch !== this.epoch || (this.folder && !safeFilePath(this.folder)))) return;
    this.target = source;
    this.directory = directory;
    this.operation = kind;
  }

  private endAction(refresh: boolean): void {
    this.operation = '';
    if (!this.online || this.owner !== this.hostId || this.treeId !== this.tree?.id) return;
    if (this.path && refresh) {
      this.preview(this.path);
    } else if (!this.path) {
      this.goFolder(this.folder);
    }
  }

  private modeOptions(): SegmentOption[] {
    return [
      { value: 'files', label: localized($r('app.string.tool_tab_files')) },
      { value: 'git', label: localized($r('app.string.tool_tab_changes')) },
      { value: 'history', label: localized($r('app.string.tool_tab_commits')) },
      { value: 'pr', label: localized($r('app.string.tool_tab_pr')) }
    ];
  }

  private crumbs(): string[] {
    return this.folder ? this.folder.split('/').filter((part: string) => !!part) : [];
  }

  private crumbTarget(index: number): string {
    return this.crumbs().slice(0, index + 1).join('/');
  }

  private fileName(): string {
    const parts = this.path.split('/');
    return parts[parts.length - 1] || this.path;
  }

  private folderSummary(): string {
    const cut = this.path.lastIndexOf('/');
    return cut > 0 ? this.path.slice(0, cut) : localized($r('app.string.tool_root'));
  }

  private canCreate(): boolean {
    return this.online && !this.loading && !this.operation && this.directoryEpoch === this.epoch &&
      (!this.folder || safeFilePath(this.folder));
  }

  private canRowActions(entry: DirectoryEntry): boolean {
    return !entry.isSymlink && safeFilePath(entry.name) && (!this.folder || safeFilePath(this.folder)) &&
      (!entry.isDirectory || fileCapability(this.caps, 'rename'));
  }

  private createMenu(): MenuElement[] {
    const items: MenuElement[] = [];
    if (fileCapability(this.caps, 'file')) {
      items.push({ value: localized($r('app.string.fm_file')), action: () => this.startAction('file') });
      items.push({ value: localized($r('app.string.fm_folder')), action: () => this.startAction('folder') });
    }
    if (fileCapability(this.caps, 'upload')) {
      items.push({ value: localized($r('app.string.fm_upload')), action: () => this.startAction('upload') });
    }
    if (!items.length) {
      items.push({ value: localized($r('app.string.fm_upgrade')), enabled: false, action: () => {} });
    }
    return items;
  }

  private fileMenu(): MenuElement[] {
    const items: MenuElement[] = [];
    const name = this.fileName();
    if (this.file && editablePreview(this.file) && fileCapability(this.caps, 'edit')) {
      items.push({ value: localized($r('app.string.fm_edit')), action: () => this.startAction('edit', name) });
    }
    items.push({ value: localized($r('app.string.fm_share')), action: () => this.startAction('share', name) });
    return items;
  }

  @Builder
  backButton(open: () => void, label: string) {
    Button({ type: ButtonType.Normal }) {
      SymbolGlyph($r('sys.symbol.chevron_left')).fontSize(22).fontColor([$r('app.color.orca_ink')])
    }
    .width(44).height(44).padding(0).borderRadius(RADIUS.control)
    .backgroundColor(Color.Transparent).focusBox(actionFocus())
    .accessibilityText(label).onClick(open)
  }

  @Builder
  crumbRow() {
    Flex({ wrap: FlexWrap.Wrap, alignItems: ItemAlign.Center }) {
      Button(localized($r('app.string.tool_root')), { type: ButtonType.Normal })
        .constraintSize({ minHeight: 44 }).padding({ left: 6, right: 8 })
        .borderRadius(RADIUS.control).fontSize(14)
        .fontColor(this.folder ? $r('app.color.orca_accent') : $r('app.color.orca_ink'))
        .backgroundColor(Color.Transparent).focusBox(actionFocus())
        .enabled(this.online && !this.loading)
        .onClick(() => this.goFolder(''))
      ForEach(this.crumbs(), (part: string, index: number) => {
        Text('/').fontSize(13).fontColor($r('app.color.orca_muted')).accessibilityLevel('no')
        Button(part, { type: ButtonType.Normal })
          .constraintSize({ minHeight: 44 }).padding({ left: 6, right: 6 })
          .borderRadius(RADIUS.control).fontSize(14)
          .fontColor(index === this.crumbs().length - 1 ? $r('app.color.orca_ink') : $r('app.color.orca_accent'))
          .backgroundColor(Color.Transparent).focusBox(actionFocus())
          .enabled(this.online && !this.loading)
          .onClick(() => this.goFolder(this.crumbTarget(index)))
      }, (part: string, index: number) => index.toString() + part)
    }.width('100%')
  }

  @Builder
  searchRow() {
    Row({ space: 8 }) {
      TextInput({ text: this.query, placeholder: localized($r('app.string.tool_search_placeholder')) })
        .layoutWeight(1).height(44).fontSize(15)
        .fontColor($r('app.color.orca_ink')).placeholderColor($r('app.color.orca_muted'))
        .padding({ left: 12, right: 12 })
        .backgroundColor($r('app.color.orca_panel'))
        .border({ width: 0.5, color: $r('app.color.orca_border_subtle') })
        .borderRadius(RADIUS.control).focusBox(actionFocus())
        .onChange(value => this.query = value).onSubmit(() => this.search())
      Button(localized($r('app.string.tool_search')), { type: ButtonType.Normal })
        .height(44).padding({ left: 10, right: 10 }).borderRadius(RADIUS.control)
        .fontSize(14).fontColor($r('app.color.orca_accent'))
        .backgroundColor($r('app.color.orca_raised'))
        .enabled(this.online && !!this.query.trim()).focusBox(actionFocus())
        .onClick(() => this.search())
    }.width('100%')
  }

  @Builder
  fileList() {
    this.searchRow()
    if (this.searching) {
      Button(localized($r('app.string.tool_back_dir')), { type: ButtonType.Normal })
        .constraintSize({ minHeight: 44 }).padding({ left: 8, right: 8 })
        .borderRadius(RADIUS.control).fontSize(14).fontColor($r('app.color.orca_accent'))
        .backgroundColor(Color.Transparent).focusBox(actionFocus())
        .onClick(() => this.goFolder(this.folder))
      if (this.matches.length) {
        GroupedCard() {
          ForEach(this.matches, (path: string, index: number) => {
            if (index > 0) {
              GroupedDivider({ insetStart: DIVIDER_INSET_TEXT })
            }
            this.row(path, localized($r('app.string.tool_open_file')), () => this.preview(path))
          }, (path: string) => path)
        }
      } else if (!this.loading && !this.problem) {
        Text($r('app.string.tool_no_files')).fontColor($r('app.color.orca_muted'))
          .padding({ left: 4, top: 4, bottom: 4 })
      }
    } else {
      this.crumbRow()
      Row({ space: 8 }) {
        if (!fileCapability(this.caps, 'file')) {
          Text($r('app.string.fm_upgrade')).fontSize(13).fontColor($r('app.color.orca_muted'))
            .layoutWeight(1).maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
        } else {
          Blank()
        }
        if (this.folder) {
          Button({ type: ButtonType.Normal }) {
            UiIcon({ glyph: $r('app.media.ui_arrow_up'), iconSize: 19, tint: $r('app.color.orca_ink') })
          }
          .width(44).height(44).padding(0).borderRadius(RADIUS.control)
          .backgroundColor($r('app.color.orca_panel'))
          .enabled(this.online && !this.loading).focusBox(actionFocus())
          .accessibilityText(localized($r('app.string.tool_up')))
          .onClick(() => this.goFolder(this.folder.split('/').slice(0, -1).join('/')))
        }
        Button({ type: ButtonType.Normal }) {
          UiIcon({ glyph: $r('app.media.ui_plus'), iconSize: 20, tint: $r('app.color.orca_ink') })
        }
        .width(44).height(44).padding(0).borderRadius(RADIUS.control)
        .backgroundColor($r('app.color.orca_raised'))
        .enabled(this.canCreate()).focusBox(actionFocus())
        .accessibilityText(localized($r('app.string.fm_actions')))
        .bindMenu(this.createMenu())
      }.width('100%').alignItems(VerticalAlign.Center)
      if (this.entries.length) {
        GroupedCard() {
          ForEach(this.entries, (entry: DirectoryEntry, index: number) => {
            if (index > 0) {
              GroupedDivider({ insetStart: DIVIDER_INSET_TEXT })
            }
            Row({ space: 0 }) {
              Column() {
                this.row(entry.name, entry.isDirectory ? localized($r('app.string.tool_dir')) : localized($r('app.string.tool_file')),
                  () => this.openRow(entry))
              }.layoutWeight(1)
              if (this.canRowActions(entry)) {
                Button({ type: ButtonType.Normal }) {
                  UiIcon({ glyph: $r('app.media.ui_ellipsis'), iconSize: 19, tint: $r('app.color.orca_muted') })
                }
                .width(44).height(44).padding(0).borderRadius(RADIUS.control)
                .backgroundColor(Color.Transparent)
                .enabled(this.online && !this.loading).focusBox(actionFocus())
                .accessibilityText(localized($r('app.string.fm_actions')) + ' ' + entry.name)
                .onClick(() => this.startAction('menu', entry.name, entry.isDirectory))
              }
            }.width('100%').alignItems(VerticalAlign.Center)
          }, (entry: DirectoryEntry) => this.folder + '/' + entry.name + ':' + entry.isDirectory + ':' + entry.isSymlink)
        }
      }
      if (this.moreEntries) {
        Button(localized($r('app.string.tool_more')), { type: ButtonType.Normal })
          .width('100%').constraintSize({ minHeight: 44 }).borderRadius(RADIUS.control)
          .fontSize(14).fontColor($r('app.color.orca_accent'))
          .backgroundColor(Color.Transparent).focusBox(actionFocus())
          .enabled(this.online && !this.loading).onClick(() => this.load(true))
      } else if (!this.entries.length && !this.loading && !this.problem) {
        Text($r('app.string.tool_empty_dir')).fontColor($r('app.color.orca_muted'))
          .padding({ left: 4, top: 4, bottom: 4 })
      }
    }
  }

  @Builder
  row(title: string, subtitle: string, open: () => void) {
    Button({ type: ButtonType.Normal }) {
      Row({ space: 10 }) {
        Text(title).fontSize(15).fontColor($r('app.color.orca_ink')).layoutWeight(1).maxLines(2)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(subtitle).fontSize(12).fontColor($r('app.color.orca_muted')).maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis }).flexShrink(0)
      }.width('100%')
    }.width('100%').constraintSize({ minHeight: 48 }).padding({ left: 12, right: 8, top: 6, bottom: 6 })
      .borderRadius(RADIUS.control).backgroundColor($r('app.color.orca_panel'))
      .focusBox(actionFocus()).enabled(this.online && !this.loading).onClick(open)
  }

  @Builder
  filePreview() {
    Row({ space: 4 }) {
      this.backButton(() => this.backFromFile(), localized($r('app.string.tool_back')))
      Column({ space: 2 }) {
        Text(this.fileName()).fontSize(16).fontWeight(FontWeight.Medium).fontColor($r('app.color.orca_ink'))
          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).width('100%')
        Text(this.folderSummary()).fontSize(12).fontColor($r('app.color.orca_muted'))
          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).width('100%')
      }.layoutWeight(1).alignItems(HorizontalAlign.Start)
      if (this.canReference && this.file) {
        Button(localized($r('app.string.tool_reference')), { type: ButtonType.Normal })
          .height(44).padding({ left: 10, right: 10 }).borderRadius(RADIUS.control)
          .fontSize(14).fontColor($r('app.color.orca_accent'))
          .backgroundColor($r('app.color.orca_raised'))
          .enabled(this.online && !this.loading).focusBox(actionFocus())
          .onClick(() => this.reference())
      }
      if (this.file && !this.searching && !this.linked && safeFilePath(this.path)) {
        Button({ type: ButtonType.Normal }) {
          UiIcon({ glyph: $r('app.media.ui_ellipsis'), iconSize: 20, tint: $r('app.color.orca_ink') })
        }
        .width(44).height(44).padding(0).borderRadius(RADIUS.control)
        .backgroundColor(Color.Transparent)
        .enabled(this.online && !this.loading).focusBox(actionFocus())
        .accessibilityText(localized($r('app.string.fm_actions')))
        .bindMenu(this.fileMenu())
      }
    }.width('100%').alignItems(VerticalAlign.Center)
    if (this.file?.truncated) {
      Text($r('app.string.tool_preview_partial')).fontSize(13).fontColor($r('app.color.orca_muted'))
    }
    if (this.file?.isImage && this.file.mimeType && /^image\/(png|jpeg|gif|webp|bmp)$/.test(this.file.mimeType) &&
      this.file.content && this.file.content.length < 700000) {
      Image('data:' + this.file.mimeType + ';base64,' + this.file.content).width('100%')
        .constraintSize({ maxHeight: 400 }).objectFit(ImageFit.Contain)
        .borderRadius(RADIUS.control)
    } else if (this.file?.isBinary || this.file?.isImage) {
      Text($r('app.string.tool_no_preview')).fontColor($r('app.color.orca_muted'))
    } else if (this.file?.content !== undefined) {
      this.source(this.file.content || localized($r('app.string.tool_empty_file')))
    }
  }

  @Builder
  source(text: string) {
    Text(text.slice(0, 120000)).fontSize(13).fontFamily('monospace').lineHeight('19fp')
      .fontColor($r('app.color.orca_ink')).wordBreak(WordBreak.BREAK_ALL).width('100%')
      .copyOption(CopyOptions.LocalDevice)
    if (text.length > 120000) {
      Text($r('app.string.tool_long_file')).fontColor($r('app.color.orca_muted'))
    }
  }

  @Builder
  diffPreview() {
    Row({ space: 4 }) {
      this.backButton(() => this.backFromFile(), localized($r('app.string.tool_back')))
      Column({ space: 2 }) {
        Text(this.fileName()).fontSize(16).fontWeight(FontWeight.Medium).fontColor($r('app.color.orca_ink'))
          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).width('100%')
        Text(this.folderSummary()).fontSize(12).fontColor($r('app.color.orca_muted'))
          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).width('100%')
      }.layoutWeight(1).alignItems(HorizontalAlign.Start)
    }.width('100%').alignItems(VerticalAlign.Center)
    if (this.diff?.kind === 'too-large' || this.diff?.tooLarge) {
      Text($r('app.string.tool_diff_too_large')).fontColor($r('app.color.orca_muted'))
    } else if (this.diff?.kind === 'binary') {
      Text($r('app.string.tool_diff_binary')).fontColor($r('app.color.orca_muted'))
    } else if (this.patch) {
      DiffText({ text: this.patch })
    } else if (this.patch === '') {
      Text($r('app.string.tool_no_diff')).fontColor($r('app.color.orca_muted'))
    } else if (this.diff?.kind === 'text') {
      SegmentedControl({
        options: [
          { value: 'before', label: localized($r('app.string.tool_before')) },
          { value: 'after', label: localized($r('app.string.tool_after')) }
        ],
        selected: this.oldSide ? 'before' : 'after',
        compact: true,
        onChange: (value: string) => this.oldSide = value === 'before'
      })
      this.source((this.oldSide ? this.diff.originalContent : this.diff.modifiedContent) ||
        localized($r('app.string.tool_empty_file')))
    }
  }

  @Builder
  commitRow(commit: GitCommit) {
    Button({ type: ButtonType.Normal }) {
      Column({ space: 3 }) {
        Text(commit.subject || localized($r('app.string.tool_untitled_commit')))
          .fontSize(15).fontColor($r('app.color.orca_ink')).maxLines(2)
          .textOverflow({ overflow: TextOverflow.Ellipsis }).width('100%')
        Text(commit.displayId || commit.id.slice(0, 10))
          .fontSize(12).fontFamily('monospace').fontFeature(TABULAR_NUMS_FEATURE)
          .fontColor($r('app.color.orca_muted')).width('100%')
      }.width('100%').alignItems(HorizontalAlign.Start)
    }.width('100%').constraintSize({ minHeight: 54 }).padding({ left: 12, right: 12, top: 8, bottom: 8 })
      .borderRadius(RADIUS.control).backgroundColor(Color.Transparent)
      .focusBox(actionFocus()).onClick(() => this.loadCommit(commit))
  }

  @Builder
  gitList() {
    if (this.path) {
      this.diffPreview()
    } else if (this.mode === 'history' && this.commit) {
      Button(localized($r('app.string.tool_back_commits')), { type: ButtonType.Normal })
        .height(44).padding({ left: 8, right: 8 }).borderRadius(RADIUS.control)
        .fontSize(14).fontColor($r('app.color.orca_accent')).backgroundColor(Color.Transparent)
        .focusBox(actionFocus()).onClick(() => this.commit = undefined)
      GroupedCard({ contentPadding: 14 }) {
        Column({ space: 6 }) {
          Text(this.commit.subject || localized($r('app.string.tool_untitled_commit')))
            .fontSize(17).fontWeight(FontWeight.Medium).fontColor($r('app.color.orca_ink')).width('100%')
          Text(this.commit.displayId || this.commit.id.slice(0, 12))
            .fontSize(13).fontFamily('monospace').fontFeature(TABULAR_NUMS_FEATURE)
            .fontColor($r('app.color.orca_muted')).width('100%').copyOption(CopyOptions.LocalDevice)
        }.width('100%').alignItems(HorizontalAlign.Start)
      }
      if (this.changes.length) {
        GroupedCard() {
          ForEach(this.changes, (change: GitChange, index: number) => {
            if (index > 0) {
              GroupedDivider({ insetStart: DIVIDER_INSET_TEXT })
            }
            this.row(change.path, changeLabel(change), () => this.openDiff(change.path, change))
          }, (change: GitChange) => change.path)
        }
      } else if (!this.loading) {
        Text($r('app.string.tool_no_diff')).fontSize(13).fontColor($r('app.color.orca_muted'))
          .padding({ left: 4 })
      }
    } else if (this.mode === 'history') {
      if (this.commits.length) {
        GroupedCard() {
          ForEach(this.commits, (commit: GitCommit, index: number) => {
            if (index > 0) {
              GroupedDivider({ insetStart: DIVIDER_INSET_TEXT })
            }
            this.commitRow(commit)
          }, (commit: GitCommit) => commit.id)
        }
      }
      if (this.historyMore) {
        Button(localized($r('app.string.tool_earlier_commits')), { type: ButtonType.Normal })
          .width('100%').constraintSize({ minHeight: 44 }).borderRadius(RADIUS.control)
          .fontSize(14).fontColor($r('app.color.orca_accent')).backgroundColor(Color.Transparent)
          .focusBox(actionFocus()).enabled(!this.loading && this.online).onClick(() => this.load(true))
      } else if (!this.commits.length && !this.loading) {
        Text($r('app.string.tool_no_changes')).fontSize(13).fontColor($r('app.color.orca_muted'))
          .padding({ left: 4 })
      }
    } else {
      if (this.status?.branch) {
        Text(this.status.branch.replace(/^refs\/heads\//, '')).fontSize(13).fontColor($r('app.color.orca_secondary'))
          .padding({ left: 4 })
      }
      if ((this.status?.entries ?? []).length) {
        GroupedCard() {
          ForEach(this.status?.entries ?? [], (change: GitChange, index: number) => {
            if (index > 0) {
              GroupedDivider({ insetStart: DIVIDER_INSET_TEXT })
            }
            this.row(change.path, changeLabel(change), () => this.openDiff(change.path, change))
          }, (change: GitChange) => change.path + '/' + (change.area ?? ''))
        }
      } else if (this.status && !this.status.entries.length && !this.status.readError) {
        Text($r('app.string.tool_no_changes')).fontColor($r('app.color.orca_muted')).padding({ left: 4 })
      }
    }
  }

  @Builder
  prView() {
    if (this.detail) {
      Button(localized($r('app.string.tool_back_checks')), { type: ButtonType.Normal })
        .height(44).padding({ left: 8, right: 8 }).borderRadius(RADIUS.control)
        .fontSize(14).fontColor($r('app.color.orca_accent')).backgroundColor(Color.Transparent)
        .focusBox(actionFocus()).onClick(() => this.detail = undefined)
      GroupedCard({ contentPadding: 14 }) {
        Column({ space: 6 }) {
          Text(this.detail.title || this.detail.name).fontSize(17).fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.orca_ink')).width('100%')
          if (this.detail.summary || this.detail.text) {
            Text(this.detail.summary ?? this.detail.text ?? '').fontSize(14).lineHeight('21fp')
              .fontColor($r('app.color.orca_ink')).width('100%').copyOption(CopyOptions.LocalDevice)
          }
        }.width('100%').alignItems(HorizontalAlign.Start)
      }
      if ((this.detail.jobs ?? []).length) {
        Text(t('page_ui_jobs', '作业')).fontSize(13).fontColor($r('app.color.orca_secondary'))
          .padding({ left: 4, top: 4 })
        GroupedCard() {
          ForEach(this.detail.jobs ?? [], (job: CheckJob, index: number) => {
            if (index > 0) {
              GroupedDivider({ insetStart: DIVIDER_INSET_TEXT })
            }
            Row({ space: 8 }) {
              Text(job.name).fontSize(14).fontColor($r('app.color.orca_ink')).layoutWeight(1)
                .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
              if (job.conclusion || job.status) {
                Text(job.conclusion || job.status).fontSize(12).fontFamily('monospace')
                  .fontColor($r('app.color.orca_muted')).flexShrink(0)
              }
            }.width('100%').constraintSize({ minHeight: 44 }).padding({ left: 12, right: 12 })
          }, (job: CheckJob, index: number) => job.name + '/' + index.toString())
        }
      }
      if ((this.detail.annotations ?? []).length) {
        Text(t('page_ui_annotations', '注释')).fontSize(13).fontColor($r('app.color.orca_secondary'))
          .padding({ left: 4, top: 4 })
        GroupedCard() {
          ForEach(this.detail.annotations ?? [], (annotation: CheckAnnotation, index: number) => {
            if (index > 0) {
              GroupedDivider({ insetStart: DIVIDER_INSET_TEXT })
            }
            Column({ space: 4 }) {
              Text([annotation.path, annotation.startLine?.toString()].filter(value => value).join(': '))
                .fontSize(12).fontFamily('monospace').fontColor($r('app.color.orca_muted'))
                .width('100%').maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
              Text(annotation.message).fontSize(13).lineHeight('19fp').fontColor($r('app.color.orca_ink'))
                .width('100%').copyOption(CopyOptions.LocalDevice)
            }.width('100%').alignItems(HorizontalAlign.Start).padding({ left: 12, right: 12, top: 8, bottom: 8 })
          }, (annotation: CheckAnnotation, index: number) =>
            (annotation.path ?? '') + ':' + (annotation.startLine?.toString() ?? '') + '/' + index.toString())
        }
      }
    } else if (this.pr) {
      GroupedCard({ contentPadding: 14 }) {
        Column({ space: 6 }) {
          Text('#' + this.pr.number.toString() + ' ' + (this.pr.title || 'PR'))
            .fontSize(18).fontWeight(FontWeight.Medium).fontColor($r('app.color.orca_ink')).width('100%')
          Text([this.pr.state, this.pr.reviewDecision].filter(value => value).join(' · '))
            .fontSize(13).fontColor($r('app.color.orca_secondary')).width('100%')
          if (this.pr.headSha) {
            Text('SHA ' + this.pr.headSha.slice(0, 12))
              .fontSize(12).fontFamily('monospace').fontFeature(TABULAR_NUMS_FEATURE)
              .fontColor($r('app.color.orca_muted')).width('100%')
          }
        }.width('100%').alignItems(HorizontalAlign.Start)
      }
      if (this.checks.length) {
        Text($r('app.string.session_pr_checks')).fontSize(13).fontColor($r('app.color.orca_secondary'))
          .padding({ left: 4, top: 4 })
        GroupedCard() {
          ForEach(this.checks, (check: PrCheck, index: number) => {
            if (index > 0) {
              GroupedDivider({ insetStart: DIVIDER_INSET_TEXT })
            }
            this.row(check.name, checkLabel(check), () => this.openCheck(check))
          }, (check: PrCheck, index: number) => check.name + '/' + index.toString())
        }
      }
    }
  }

  @Builder
  fileAction() {
    if (this.tree) {
      WorkspaceFileAction({ service: this.service, hostId: this.hostId, treeId: this.tree.id,
        epoch: this.epoch, online: this.online, caps: this.caps, initial: this.operation,
        folder: this.folder, source: this.target, directory: this.directory, baseline: this.file?.content ?? '',
        guard: this.guard, sameWorkspace: (action: string) => this.visible && this.owner === this.hostId &&
          this.treeId === this.tree?.id && !!this.operation && (!this.tree?.isArchived || action === 'share'),
        finish: (refresh: boolean) => this.endAction(refresh) })
    }
  }

  build() {
    Column({ space: 8 }) {
      if (this.operation !== 'edit') {
        Flex({ wrap: FlexWrap.Wrap, alignItems: ItemAlign.Center }) {
          Row({ space: 6 }) {
            Column() {
              SegmentedControl({
                options: this.modeOptions(),
                selected: this.mode,
                compact: true,
                disabled: !!this.operation,
                onChange: (value: string) => this.switchMode(value)
              })
            }.layoutWeight(1)
            IconButton({
              glyph: $r('app.media.ui_refresh_cw'),
              label: localized($r('app.string.tool_refresh')),
              available: this.online && !this.loading && !this.operation,
              action: () => this.switchModeRefresh()
            })
          }.width('100%').alignItems(VerticalAlign.Center)
        }.width('100%').padding({ left: 12, right: 8 }).enabled(!this.operation)
      }
      if (!this.online) {
        Notice({ title: localized($r('app.string.tool_wait_connection')) })
      }
      if (this.loading) {
        Text($r('app.string.tool_loading')).fontColor($r('app.color.orca_muted'))
      }
      if (this.problem || this.hint) {
        Notice({ title: this.problem || this.hint })
      }
      if (this.mode === 'files' && this.operation === 'edit') {
        Column() {
          this.fileAction()
        }.width('100%').layoutWeight(1).constraintSize({ maxWidth: 850 }).padding(14)
          .alignItems(HorizontalAlign.Start)
      } else {
        Scroll() {
          Column({ space: 10 }) {
            if (this.mode === 'files') {
              if (this.operation) {
                this.fileAction()
              } else if (this.path) {
                this.filePreview()
              } else {
                this.fileList()
              }
            } else if (this.mode === 'pr') {
              this.prView()
            } else {
              this.gitList()
            }
          }.width('100%').constraintSize({ maxWidth: 850 }).alignItems(HorizontalAlign.Start).padding(14)
        }.width('100%').layoutWeight(1).align(Alignment.Top).scrollBar(BarState.Off)
      }
    }.width('100%').height('100%').backgroundColor($r('app.color.orca_background'))
  }

  private switchModeRefresh(): void {
    if (this.mode === 'files' && this.path) {
      this.preview(this.path);
    } else if (this.mode === 'files' && this.searching) {
      this.search();
    } else if (this.mode === 'history' && this.commit) {
      this.loadCommit(this.commit);
      this.path = '';
    } else if (this.mode === 'git' && this.path) {
      this.openDiff(this.path, this.activeChange);
    } else {
      this.load(false, true);
    }
  }
}
