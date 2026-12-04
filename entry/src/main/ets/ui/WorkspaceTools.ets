import { OrcaClientService } from '../app/OrcaClientService';
import type { Worktree } from '../rpc/RuntimeRpc';
import {
  CheckAnnotation, CheckJob, DirectoryEntry, FilePreview, GitChange, GitCommit, GitDiff, GitStatus, PrCheck,
  PrCheckDetails, PullRequest, WorkspaceRpc, workspacePath
} from '../rpc/WorkspaceRpc';
import { RpcError } from '../rpc/RpcConnection';
import { DiffText } from './ChatMarkdown';
import { Notice } from './Chrome';
import { friendlyError } from './models/Presentation';
import { workspaceDiff } from './models/WorkspaceDiff';

function changeLabel(change: GitChange): string {
  if (change.conflictStatus === 'unresolved') {
    return '有冲突';
  }
  return change.area === 'staged' ? '已暂存' : change.area === 'untracked' ? '未跟踪' :
    change.area === 'unstaged' ? '未暂存' : change.status;
}

function checkLabel(check: PrCheck): string {
  switch (check.conclusion || check.status) {
    case 'success': return '通过';
    case 'failure': return '失败';
    case 'queued': return '排队中';
    case 'in_progress': return '运行中';
    case 'action_required': return '需要处理';
    case 'skipped': return '已跳过';
    case 'cancelled': return '已取消';
    case 'timed_out': return '超时';
    default: return check.conclusion || check.status;
  }
}

@Component
export struct WorkspaceTools {
  @Require service?: OrcaClientService = undefined;
  @Require tree?: Worktree = undefined;
  @Prop hostId: string = '';
  @Prop initialMode: string = 'files';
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
    const current = (): boolean => this.visible && this.generation === generation;
    this.loading = true;
    this.problem = '';
    this.hint = '';
    try {
      await job(this.service!.rpcFor(this.hostId).workspace, current);
    } catch (error) {
      if (current()) {
        if (error instanceof RpcError && error.code === 'binary_file') {
          this.hint = '此文件是二进制文件。';
        } else {
          this.problem = friendlyError(error as Error, '电脑无法读取这里的内容。');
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
        this.read(async (rpc, current) => {
          const after = more ? this.entries[this.entries.length - 1] : undefined;
          const listing = await rpc.readDir(this.selector(), this.folder, after);
          if (current()) {
            const rows = listing.entries.filter(row => !!workspacePath(row.name) && !row.name.includes('/') &&
              !row.name.includes('\\'));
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
              this.problem = '电脑未能完整读取 Git 状态。';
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
        this.problem = '电脑找不到该工作区文件。';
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
        this.hint = '这座仓库没有可读取的 GitHub 远端。';
        return;
      }
      const git = await rpc.gitStatus(this.selector());
      const branch = (git.branch ?? this.tree!.branch ?? '').replace(/^refs\/heads\//, '');
      if (!current()) {
        return;
      }
      if (!branch || branch === 'HEAD') {
        this.hint = '当前工作区没有可查询的分支。';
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
        this.hint = '电脑没有找到此分支关联的 PR。';
      } else if (!pr.headSha) {
        this.hint = '电脑未返回 PR 的头提交，无法核对检查结果。';
      } else {
        const checks = await rpc.pullRequestChecks(this.repo(), pr, force);
        if (current()) {
          this.checks = checks.filter(check => !check.observedHeadSha ||
            check.observedHeadSha.toLowerCase() === pr.headSha?.toLowerCase());
          if (checks.length !== this.checks.length) {
            this.hint = '有检查结果来自其他提交，已跳过。';
          } else if (!checks.length) {
            this.hint = '此提交没有检查记录。';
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
        this.hint = '电脑未返回检查详情。';
      }
    });
  }

  private backFromFile(): void {
    this.path = '';
    this.activeChange = undefined;
    this.diff = undefined;
    this.file = undefined;
    this.problem = '';
    if (this.mode === 'git' && !this.status) {
      this.load();
    }
  }

  @Builder
  fileList() {
    Row({ space: 8 }) {
      TextInput({ text: this.query, placeholder: '搜索文件名或路径' }).layoutWeight(1)
        .onChange(value => this.query = value).onSubmit(() => this.search())
      Button('搜索').enabled(this.online && !!this.query.trim()).onClick(() => this.search())
    }.width('100%')
    if (this.searching) {
      Button('返回目录').onClick(() => this.goFolder(this.folder))
      ForEach(this.matches, (path: string) => {
        this.row(path, '打开文件', () => this.preview(path))
      }, (path: string) => path)
      if (!this.loading && !this.matches.length && !this.problem) {
        Text('没有匹配的文件').fontColor($r('app.color.orca_muted'))
      }
    } else {
      Text(this.folder || '工作区根目录').fontColor($r('app.color.orca_muted'))
      if (this.folder) {
        Button('上一级').onClick(() => this.goFolder(this.folder.split('/').slice(0, -1).join('/')))
      }
      ForEach(this.entries, (entry: DirectoryEntry) => {
        this.row(entry.name, entry.isDirectory ? '目录' : '文件', () => this.openRow(entry))
      }, (entry: DirectoryEntry) => entry.name)
      if (this.moreEntries) {
        Button('更多文件').enabled(this.online && !this.loading).onClick(() => this.load(true))
      } else if (!this.entries.length && !this.loading && !this.problem) {
        Text('此目录没有文件').fontColor($r('app.color.orca_muted'))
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
    }.width('100%').constraintSize({ minHeight: 44 }).padding(9).backgroundColor($r('app.color.orca_panel'))
      .enabled(this.online && !this.loading).onClick(open)
  }

  @Builder
  filePreview() {
    Row({ space: 8 }) {
      Button('返回').onClick(() => this.backFromFile())
      Text(this.path).fontSize(14).fontColor($r('app.color.orca_ink')).layoutWeight(1)
        .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
      if (this.canReference && this.file) {
        Button('引用到对话').enabled(this.online && !this.loading).onClick(() => this.reference())
      }
    }.width('100%')
    if (this.file?.truncated) {
      Text('仅显示电脑返回的预览部分。').fontColor($r('app.color.orca_muted'))
    }
    if (this.file?.isImage && this.file.mimeType && /^image\/(png|jpeg|gif|webp|bmp)$/.test(this.file.mimeType) &&
      this.file.content && this.file.content.length < 700000) {
      Image('data:' + this.file.mimeType + ';base64,' + this.file.content).width('100%')
        .constraintSize({ maxHeight: 400 }).objectFit(ImageFit.Contain)
    } else if (this.file?.isBinary || this.file?.isImage) {
      Text('此文件没有可显示的文本预览。').fontColor($r('app.color.orca_muted'))
    } else if (this.file?.content !== undefined) {
      this.source(this.file.content || '空文件')
    }
  }

  @Builder
  source(text: string) {
    Text(text.slice(0, 120000)).fontSize(13).fontFamily('monospace').lineHeight('19fp')
      .fontColor($r('app.color.orca_ink')).wordBreak(WordBreak.BREAK_ALL).width('100%')
      .copyOption(CopyOptions.LocalDevice)
    if (text.length > 120000) {
      Text('内容较长，仅显示开头。').fontColor($r('app.color.orca_muted'))
    }
  }

  @Builder
  diffPreview() {
    Row({ space: 8 }) {
      Button('返回').onClick(() => this.backFromFile())
      Text(this.path).fontSize(14).fontColor($r('app.color.orca_ink')).layoutWeight(1)
        .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
    }.width('100%')
    if (this.diff?.kind === 'too-large' || this.diff?.tooLarge) {
      Text('文件超出电脑允许的比较大小。').fontColor($r('app.color.orca_muted'))
    } else if (this.diff?.kind === 'binary') {
      Text('该文件是二进制文件。').fontColor($r('app.color.orca_muted'))
    } else if (this.patch) {
      DiffText({ text: this.patch })
    } else if (this.patch === '') {
      Text('当前比较范围内没有文本变化。').fontColor($r('app.color.orca_muted'))
    } else if (this.diff?.kind === 'text') {
      Row({ space: 8 }) {
        Button('改动前').enabled(!this.oldSide).onClick(() => this.oldSide = true)
        Button('改动后').enabled(this.oldSide).onClick(() => this.oldSide = false)
      }
      this.source((this.oldSide ? this.diff.originalContent : this.diff.modifiedContent) || '空文件')
    }
  }

  @Builder
  gitList() {
    if (this.path) {
      this.diffPreview()
    } else if (this.mode === 'history' && this.commit) {
      Button('返回提交记录').onClick(() => this.commit = undefined)
      Text(this.commit.subject || this.commit.id.slice(0, 12)).fontColor($r('app.color.orca_ink'))
      ForEach(this.changes, (change: GitChange) => {
        this.row(change.path, changeLabel(change), () => this.openDiff(change.path, change))
      }, (change: GitChange) => change.path)
    } else if (this.mode === 'history') {
      ForEach(this.commits, (commit: GitCommit) => {
        this.row(commit.subject || '无标题提交', commit.displayId || commit.id.slice(0, 10), () => this.loadCommit(commit))
      }, (commit: GitCommit) => commit.id)
      if (this.historyMore) {
        Button('更早的提交').enabled(!this.loading && this.online).onClick(() => this.load(true))
      }
    } else {
      if (this.status?.branch) {
        Text(this.status.branch.replace(/^refs\/heads\//, '')).fontColor($r('app.color.orca_muted'))
      }
      ForEach(this.status?.entries ?? [], (change: GitChange) => {
        this.row(change.path, changeLabel(change), () => this.openDiff(change.path, change))
      }, (change: GitChange) => change.path + '/' + (change.area ?? ''))
      if (this.status && !this.status.entries.length && !this.status.readError) {
        Text('没有未提交的改动').fontColor($r('app.color.orca_muted'))
      }
    }
  }

  @Builder
  prView() {
    if (this.detail) {
      Button('返回检查列表').onClick(() => this.detail = undefined)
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

  build() {
    Column({ space: 8 }) {
      Flex({ wrap: FlexWrap.Wrap }) {
        Button('文件').margin(3).enabled(this.mode !== 'files').onClick(() => this.switchMode('files'))
        Button('改动').margin(3).enabled(this.mode !== 'git').onClick(() => this.switchMode('git'))
        Button('提交').margin(3).enabled(this.mode !== 'history').onClick(() => this.switchMode('history'))
        Button('PR 检查').margin(3).enabled(this.mode !== 'pr').onClick(() => this.switchMode('pr'))
        Button('刷新').margin(3).enabled(this.online && !this.loading).onClick(() => this.switchModeRefresh())
      }.width('100%').padding({ left: 12, right: 12 })
      if (!this.online) {
        Notice({ title: '等待连接电脑' })
      }
      if (this.loading) {
        Text('正在读取…').fontColor($r('app.color.orca_muted'))
      }
      if (this.problem || this.hint) {
        Notice({ title: this.problem || this.hint })
      }
      Scroll() {
        Column({ space: 9 }) {
          if (this.mode === 'files') {
            if (this.path) {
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
      }.width('100%').layoutWeight(1).align(Alignment.Top)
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
