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
import { Notice } from './Chrome';
import { RADIUS } from './theme/Theme';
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

  @Builder
  fileList() {
    Row({ space: 8 }) {
      TextInput({ text: this.query, placeholder: localized($r('app.string.tool_search_placeholder')) }).layoutWeight(1)
        .onChange(value => this.query = value).onSubmit(() => this.search())
      Button(localized($r('app.string.tool_search'))).enabled(this.online && !!this.query.trim()).onClick(() => this.search())
    }.width('100%')
    if (this.searching) {
      Button(localized($r('app.string.tool_back_dir'))).onClick(() => this.goFolder(this.folder))
      ForEach(this.matches, (path: string) => {
        this.row(path, localized($r('app.string.tool_open_file')), () => this.preview(path))
      }, (path: string) => path)
      if (!this.loading && !this.matches.length && !this.problem) {
        Text($r('app.string.tool_no_files')).fontColor($r('app.color.orca_muted'))
      }
    } else {
      Text(this.folder || localized($r('app.string.tool_root'))).fontColor($r('app.color.orca_muted'))
      if (this.folder) {
        Button(localized($r('app.string.tool_up'))).onClick(() => this.goFolder(this.folder.split('/').slice(0, -1).join('/')))
      }
      Flex({ wrap: FlexWrap.Wrap }) {
        if (fileCapability(this.caps, 'file')) {
          Button(localized($r('app.string.fm_file'))).margin(3).onClick(() => this.startAction('file'))
          Button(localized($r('app.string.fm_folder'))).margin(3).onClick(() => this.startAction('folder'))
        }
        if (fileCapability(this.caps, 'upload')) {
          Button(localized($r('app.string.fm_upload'))).margin(3).onClick(() => this.startAction('upload'))
        }
      }.enabled(this.online && !this.loading && this.directoryEpoch === this.epoch && (!this.folder || safeFilePath(this.folder)))
      if (!fileCapability(this.caps, 'file')) {
        Text($r('app.string.fm_upgrade')).fontSize(13).fontColor($r('app.color.orca_muted'))
      }
      ForEach(this.entries, (entry: DirectoryEntry) => {
        Row({ space: 5 }) {
          Column() {
            this.row(entry.name, entry.isDirectory ? localized($r('app.string.tool_dir')) : localized($r('app.string.tool_file')), () => this.openRow(entry))
          }.layoutWeight(1)
          if (!entry.isSymlink && safeFilePath(entry.name) && (!this.folder || safeFilePath(this.folder)) &&
            (!entry.isDirectory || fileCapability(this.caps, 'rename'))) {
            Button('…').accessibilityText(localized($r('app.string.fm_actions')) + ' ' + entry.name)
              .enabled(this.online && !this.loading).onClick(() => this.startAction('menu', entry.name, entry.isDirectory))
          }
        }.width('100%')
      }, (entry: DirectoryEntry) => this.folder + '/' + entry.name + ':' + entry.isDirectory + ':' + entry.isSymlink)
      if (this.moreEntries) {
        Button(localized($r('app.string.tool_more'))).enabled(this.online && !this.loading).onClick(() => this.load(true))
      } else if (!this.entries.length && !this.loading && !this.problem) {
        Text($r('app.string.tool_empty_dir')).fontColor($r('app.color.orca_muted'))
      }
    }
  }

  @Builder
  row(title: string, subtitle: string, open: () => void) {
    Button({ type: ButtonType.Normal }) {
      Row({ space: 10 }) {
        Text(title).fontSize(14).fontColor($r('app.color.orca_ink')).layoutWeight(1).maxLines(3)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(subtitle).fontSize(12).fontColor($r('app.color.orca_muted'))
      }.width('100%')
    }.width('100%').constraintSize({ minHeight: 44 }).padding(9).borderRadius(RADIUS.control).backgroundColor($r('app.color.orca_panel'))
      .enabled(this.online && !this.loading).onClick(open)
  }

  @Builder
  filePreview() {
    Row({ space: 8 }) {
      Button(localized($r('app.string.tool_back'))).onClick(() => this.backFromFile())
      Text(this.path).fontSize(14).fontColor($r('app.color.orca_ink')).layoutWeight(1)
        .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
      if (this.canReference && this.file) {
        Button(localized($r('app.string.tool_reference'))).enabled(this.online && !this.loading).onClick(() => this.reference())
      }
    }.width('100%')
    if (this.file && !this.searching && !this.linked && safeFilePath(this.path)) {
      Row({ space: 8 }) {
        if (editablePreview(this.file) && fileCapability(this.caps, 'edit')) {
          Button(localized($r('app.string.fm_edit'))).onClick(() => this.startAction('edit', this.path.split('/').pop()!))
        }
        Button(localized($r('app.string.fm_share'))).onClick(() => this.startAction('share', this.path.split('/').pop()!))
      }.enabled(this.online && !this.loading)
    }
    if (this.file?.truncated) {
      Text($r('app.string.tool_preview_partial')).fontColor($r('app.color.orca_muted'))
    }
    if (this.file?.isImage && this.file.mimeType && /^image\/(png|jpeg|gif|webp|bmp)$/.test(this.file.mimeType) &&
      this.file.content && this.file.content.length < 700000) {
      Image('data:' + this.file.mimeType + ';base64,' + this.file.content).width('100%')
        .constraintSize({ maxHeight: 400 }).objectFit(ImageFit.Contain)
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
    Row({ space: 8 }) {
      Button(localized($r('app.string.tool_back'))).onClick(() => this.backFromFile())
      Text(this.path).fontSize(14).fontColor($r('app.color.orca_ink')).layoutWeight(1)
        .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
    }.width('100%')
    if (this.diff?.kind === 'too-large' || this.diff?.tooLarge) {
      Text($r('app.string.tool_diff_too_large')).fontColor($r('app.color.orca_muted'))
    } else if (this.diff?.kind === 'binary') {
      Text($r('app.string.tool_diff_binary')).fontColor($r('app.color.orca_muted'))
    } else if (this.patch) {
      DiffText({ text: this.patch })
    } else if (this.patch === '') {
      Text($r('app.string.tool_no_diff')).fontColor($r('app.color.orca_muted'))
    } else if (this.diff?.kind === 'text') {
      Row({ space: 8 }) {
        Button(localized($r('app.string.tool_before'))).enabled(!this.oldSide).onClick(() => this.oldSide = true)
        Button(localized($r('app.string.tool_after'))).enabled(this.oldSide).onClick(() => this.oldSide = false)
      }
      this.source((this.oldSide ? this.diff.originalContent : this.diff.modifiedContent) || localized($r('app.string.tool_empty_file')))
    }
  }

  @Builder
  gitList() {
    if (this.path) {
      this.diffPreview()
    } else if (this.mode === 'history' && this.commit) {
      Button(localized($r('app.string.tool_back_commits'))).onClick(() => this.commit = undefined)
      Text(this.commit.subject || this.commit.id.slice(0, 12)).fontColor($r('app.color.orca_ink'))
      ForEach(this.changes, (change: GitChange) => {
        this.row(change.path, changeLabel(change), () => this.openDiff(change.path, change))
      }, (change: GitChange) => change.path)
    } else if (this.mode === 'history') {
      ForEach(this.commits, (commit: GitCommit) => {
        this.row(commit.subject || localized($r('app.string.tool_untitled_commit')), commit.displayId || commit.id.slice(0, 10), () => this.loadCommit(commit))
      }, (commit: GitCommit) => commit.id)
      if (this.historyMore) {
        Button(localized($r('app.string.tool_earlier_commits'))).enabled(!this.loading && this.online).onClick(() => this.load(true))
      }
    } else {
      if (this.status?.branch) {
        Text(this.status.branch.replace(/^refs\/heads\//, '')).fontColor($r('app.color.orca_muted'))
      }
      ForEach(this.status?.entries ?? [], (change: GitChange) => {
        this.row(change.path, changeLabel(change), () => this.openDiff(change.path, change))
      }, (change: GitChange) => change.path + '/' + (change.area ?? ''))
      if (this.status && !this.status.entries.length && !this.status.readError) {
        Text($r('app.string.tool_no_changes')).fontColor($r('app.color.orca_muted'))
      }
    }
  }

  @Builder
  prView() {
    if (this.detail) {
      Button(localized($r('app.string.tool_back_checks'))).onClick(() => this.detail = undefined)
      Text(this.detail.title || this.detail.name).fontColor($r('app.color.orca_ink')).fontSize(17)
      this.source(this.detail.summary ?? this.detail.text ?? '')
      ForEach(this.detail.jobs ?? [], (job: CheckJob) => {
        Text(job.name + (job.conclusion || job.status ? ' · ' + (job.conclusion || job.status) : ''))
          .fontColor($r('app.color.orca_ink'))
      })
      ForEach(this.detail.annotations ?? [], (annotation: CheckAnnotation) => {
        Text([annotation.path, annotation.startLine?.toString(), annotation.message].filter(value => value).join(' · '))
          .fontColor($r('app.color.orca_muted')).fontSize(13)
      })
    } else if (this.pr) {
      Text('#' + this.pr.number.toString() + ' ' + (this.pr.title || 'PR'))
        .fontSize(18).fontColor($r('app.color.orca_ink'))
      Text([this.pr.state, this.pr.reviewDecision, this.pr.headSha?.slice(0, 12)].filter(value => value).join(' · '))
        .fontColor($r('app.color.orca_muted')).fontSize(13)
      ForEach(this.checks, (check: PrCheck) => {
        this.row(check.name, checkLabel(check), () => this.openCheck(check))
      }, (check: PrCheck, index: number) => check.name + '/' + index.toString())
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
        Flex({ wrap: FlexWrap.Wrap }) {
          Button(localized($r('app.string.tool_tab_files'))).margin(3).enabled(this.mode !== 'files').onClick(() => this.switchMode('files'))
          Button(localized($r('app.string.tool_tab_changes'))).margin(3).enabled(this.mode !== 'git').onClick(() => this.switchMode('git'))
          Button(localized($r('app.string.tool_tab_commits'))).margin(3).enabled(this.mode !== 'history').onClick(() => this.switchMode('history'))
          Button(localized($r('app.string.tool_tab_pr'))).margin(3).enabled(this.mode !== 'pr').onClick(() => this.switchMode('pr'))
          Button(localized($r('app.string.tool_refresh'))).margin(3).enabled(this.online && !this.loading).onClick(() => this.switchModeRefresh())
        }.width('100%').padding({ left: 12, right: 12 }).enabled(!this.operation)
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
          Column({ space: 9 }) {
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
