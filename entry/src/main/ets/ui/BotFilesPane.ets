import { OrcaClientService } from '../app/OrcaClientService';
import { botFolderWorktreeTarget } from '../rpc/BotRpc';
import { validEntry } from '../rpc/FileOperations';
import { RpcError } from '../rpc/RpcConnection';
import { DirectoryEntry, FilePreview, workspacePath } from '../rpc/WorkspaceRpc';
import { LoadingSkeleton, Notice, actionFocus } from './Chrome';
import { FloatingSearchBar } from './FloatingSearchBar';
import { UiIcon } from './IconControls';
import { withGestureBottom } from './models/Batch1Polish';
import { localized } from './models/Localized';
import { friendlyError } from './models/Presentation';
import { DIVIDER_INSET_ICON, GroupedCard, GroupedDivider } from './primitives/GroupedCard';
import { PRESS_OPACITY } from './theme/Motion';
import { RADIUS } from './theme/Theme';

@Component
export struct BotFilesPane {
  @Require service?: OrcaClientService = undefined;
  @Prop hostId: string = '';
  @Prop @Watch('targetChanged') folderWorkspaceId: string = '';
  @Prop @Watch('targetChanged') online: boolean = false;
  @Prop @Watch('targetChanged') epoch: number = 0;
  @Prop wide: boolean = false;
  @Prop bottomInset: number = 0;
  @Prop gestureBottom: number = 0;
  @Prop keyboardVisible: boolean = false;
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
  private visible = false;
  private generation = 0;
  private lastEpoch = -1;

  aboutToAppear(): void {
    this.visible = true;
    this.lastEpoch = this.epoch;
    this.load(false);
  }

  aboutToDisappear(): void {
    this.visible = false;
    this.generation++;
  }

  private target(): string {
    return botFolderWorktreeTarget(this.folderWorkspaceId);
  }

  private targetChanged(): void {
    if (!this.visible) {
      return;
    }
    if (!this.online) {
      this.generation++;
      this.loading = false;
      return;
    }
    if (this.lastEpoch !== this.epoch) {
      this.lastEpoch = this.epoch;
      if (this.path) {
        this.preview(this.path);
      } else {
        this.load(false);
      }
    }
  }

  private async load(more: boolean): Promise<void> {
    const worktree = this.target();
    if (!worktree || !this.online || !this.visible) {
      return;
    }
    const generation = ++this.generation;
    const current = (): boolean => this.visible && this.online && this.generation === generation;
    if (!more) {
      this.entries = [];
      this.moreEntries = false;
    }
    this.loading = true;
    this.problem = '';
    this.hint = '';
    try {
      const after = more ? this.entries[this.entries.length - 1] : undefined;
      const listing = await this.service!.rpcFor(this.hostId).workspace.readDir(worktree, this.folder, after);
      if (current()) {
        const rows = listing.entries.filter(row => !!row && validEntry(row.name, row.isDirectory, row.isSymlink) &&
          !!workspacePath(row.name));
        const previous = more ? this.entries : [];
        this.entries = previous.concat(rows.filter(row => !previous.some(old => old.name === row.name)));
        this.moreEntries = listing.hasMore && rows.length > 0;
      }
    } catch (error) {
      if (current()) {
        this.problem = friendlyError(error as Error, localized($r('app.string.tool_read_failed')));
      }
    } finally {
      if (current()) {
        this.loading = false;
      }
    }
  }

  private async preview(relativePath: string): Promise<void> {
    const worktree = this.target();
    if (!worktree || !this.online || !this.visible) {
      return;
    }
    const generation = ++this.generation;
    const current = (): boolean => this.visible && this.online && this.generation === generation;
    this.path = relativePath;
    this.file = undefined;
    this.loading = true;
    this.problem = '';
    this.hint = '';
    try {
      const result = await this.service!.rpcFor(this.hostId).workspace.readFile(worktree, relativePath);
      if (current()) {
        this.file = result;
        if (result.isBinary || result.isImage) {
          this.hint = localized($r('app.string.tool_binary'));
        }
      }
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

  private async search(raw: string): Promise<void> {
    this.query = raw;
    const trimmed = raw.trim();
    if (!trimmed) {
      this.searching = false;
      this.matches = [];
      return;
    }
    const worktree = this.target();
    if (!worktree || !this.online || !this.visible) {
      return;
    }
    const generation = ++this.generation;
    const current = (): boolean => this.visible && this.online && this.generation === generation &&
      this.query.trim() === trimmed;
    this.path = '';
    this.searching = true;
    this.matches = [];
    this.loading = true;
    this.problem = '';
    try {
      const rows = await this.service!.rpcFor(this.hostId).workspace.searchFiles(worktree, trimmed);
      if (current()) {
        this.matches = rows;
      }
    } catch (error) {
      if (current()) {
        this.problem = friendlyError(error as Error, localized($r('app.string.tool_read_failed')));
      }
    } finally {
      if (current()) {
        this.loading = false;
      }
    }
  }

  private goUp(): void {
    if (this.path) {
      this.path = '';
      this.file = undefined;
      this.hint = '';
      return;
    }
    const slash = this.folder.lastIndexOf('/');
    this.folder = slash >= 0 ? this.folder.slice(0, slash) : '';
    this.load(false);
  }

  private openEntry(row: DirectoryEntry): void {
    if (row.isSymlink && row.isDirectory) {
      this.hint = localized($r('app.string.fm_link'));
      return;
    }
    const next = this.folder ? this.folder + '/' + row.name : row.name;
    if (row.isDirectory) {
      this.folder = next;
      this.searching = false;
      this.load(false);
    } else {
      this.preview(next);
    }
  }

  private listBottomPadding(): number {
    return withGestureBottom(this.wide ? 16 : 74 + Math.max(0, this.bottomInset),
      this.gestureBottom, this.keyboardVisible);
  }

  @Builder
  searchBar() {
    FloatingSearchBar({
      query: this.query,
      placeholder: '搜索文件',
      searchA11y: '搜索文件',
      showFilter: false,
      showAdd: false,
      bottomInset: this.wide ? 0 : this.bottomInset,
      gestureBottom: this.gestureBottom,
      keyboardVisible: this.keyboardVisible,
      onQueryChange: (value: string) => {
        this.search(value);
      },
      onSubmit: () => {}
    })
  }

  @Builder
  fileRow(row: DirectoryEntry) {
    Button({ type: ButtonType.Normal }) {
      Row({ space: 12 }) {
        Stack({ alignContent: Alignment.Center }) {
          if (row.isDirectory) {
            SymbolGlyph($r('sys.symbol.folder')).fontSize(20).fontColor([$r('app.color.orca_muted')])
          } else {
            UiIcon({ glyph: $r('app.media.ui_file_text'), iconSize: 19, tint: $r('app.color.orca_muted') })
          }
        }.width(20).height(24).flexShrink(0)
        Text(row.name).fontSize(16).fontColor($r('app.color.orca_ink'))
          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
        if (row.isDirectory) {
          SymbolGlyph($r('sys.symbol.chevron_right')).fontSize(14).fontColor([$r('app.color.orca_muted')])
        }
      }.width('100%')
    }.width('100%').height(50).padding({ left: 14, right: 14 }).borderRadius(RADIUS.control).backgroundColor(Color.Transparent)
      .focusBox(actionFocus()).hoverEffect(HoverEffect.Highlight)
      .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
      .accessibilityText(row.name)
      .onClick(() => this.openEntry(row))
  }

  @Builder
  searchRow(match: string) {
    Button({ type: ButtonType.Normal }) {
      Row({ space: 10 }) {
        UiIcon({ glyph: $r('app.media.ui_file_text'), iconSize: 19, tint: $r('app.color.orca_muted') })
        Text(match).fontSize(15).fontColor($r('app.color.orca_ink'))
          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
      }.width('100%')
    }.width('100%').height(48).padding({ left: 14, right: 14 }).borderRadius(RADIUS.control).backgroundColor(Color.Transparent)
      .focusBox(actionFocus()).hoverEffect(HoverEffect.Highlight)
      .stateStyles({ pressed: { .opacity(PRESS_OPACITY) }, normal: { .opacity(1) } })
      .accessibilityText(match)
      .onClick(() => this.preview(match))
  }

  build() {
    Column() {
      if (!this.target()) {
        Notice({ title: localized($r('app.string.bot_files_no_folder')) })
      } else if (!this.online) {
        Notice({ title: localized($r('app.string.bot_wait_connection')) })
      } else {
        if (this.folder || this.path) {
          Row({ space: 6 }) {
            Button({ type: ButtonType.Normal }) {
              Row({ space: 4 }) {
                SymbolGlyph($r('sys.symbol.chevron_left')).fontSize(15).fontColor([$r('app.color.orca_accent')])
                Text(localized($r('app.string.action_back'))).fontSize(13).fontColor($r('app.color.orca_accent'))
              }
            }.height(34).padding({ left: 8, right: 8 }).borderRadius(RADIUS.control).backgroundColor(Color.Transparent)
              .focusBox(actionFocus()).onClick(() => this.goUp())
            Text(this.path || this.folder).fontSize(13).fontColor($r('app.color.orca_muted'))
              .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
            Text(localized($r('app.string.bot_files_readonly'))).fontSize(11).fontColor($r('app.color.orca_muted'))
          }.width('100%').padding({ left: 8, right: 14, top: 4, bottom: 4 })
        }
        if (this.wide) {
          this.searchBar()
        }
        Stack({ alignContent: Alignment.Bottom }) {
          Column() {
            if (this.problem) {
              Notice({ title: this.problem, action: localized($r('app.string.action_retry')),
                onAction: () => this.path ? this.preview(this.path) : this.load(false) })
            }
            if (this.hint) {
              Notice({ title: this.hint })
            }
            if (this.path) {
              Scroll() {
                Column({ space: 8 }) {
                  if (this.loading) {
                    LoadingSkeleton({ label: localized($r('app.string.loading')), rows: [0, 1, 2] })
                  } else if (this.file?.content !== undefined && !this.file.isBinary && !this.file.isImage) {
                    Text(this.file.content).fontSize(13).lineHeight('20fp').fontFamily('monospace')
                      .fontColor($r('app.color.orca_ink')).copyOption(CopyOptions.LocalDevice)
                      .textSelectable(TextSelectableMode.SELECTABLE_FOCUSABLE).width('100%')
                  }
                }.width('100%').padding({ left: 16, right: 16, top: 16, bottom: this.listBottomPadding() })
                  .alignItems(HorizontalAlign.Start)
              }.width('100%').layoutWeight(1).align(Alignment.Top).scrollBar(BarState.Off)
            } else {
              Scroll() {
                Column({ space: 10 }) {
                  if (this.searching) {
                    if (this.matches.length) {
                      GroupedCard() {
                        ForEach(this.matches, (match: string, index: number) => {
                          if (index > 0) {
                            GroupedDivider({ insetStart: DIVIDER_INSET_ICON })
                          }
                          this.searchRow(match)
                        }, (match: string) => match)
                      }
                    } else if (!this.loading && !this.problem) {
                      Notice({ title: localized($r('app.string.no_matching_files')) })
                    }
                  } else {
                    if (this.entries.length) {
                      GroupedCard() {
                        ForEach(this.entries, (row: DirectoryEntry, index: number) => {
                          if (index > 0) {
                            GroupedDivider({ insetStart: DIVIDER_INSET_ICON })
                          }
                          this.fileRow(row)
                        }, (row: DirectoryEntry) => (row.isDirectory ? 'd:' : 'f:') + row.name)
                      }
                    }
                    if (this.moreEntries) {
                      Button(localized($r('app.string.load_earlier'))).height(40).margin({ left: 4 })
                        .focusBox(actionFocus()).onClick(() => this.load(true))
                    }
                    if (this.loading && !this.entries.length) {
                      LoadingSkeleton({ label: localized($r('app.string.loading')), rows: [0, 1, 2] })
                    } else if (!this.loading && !this.entries.length && !this.problem) {
                      Notice({ title: localized($r('app.string.bot_files_empty')) })
                    }
                  }
                }
                .width('100%')
                .padding({ left: 12, right: 12, top: 4, bottom: this.listBottomPadding() })
                .alignItems(HorizontalAlign.Start)
              }.width('100%').layoutWeight(1).align(Alignment.Top).scrollBar(BarState.Off)
            }
          }.width('100%').height('100%')
          if (!this.wide) {
            this.searchBar()
          }
        }.width('100%').layoutWeight(1)
      }
    }.width('100%').height('100%').backgroundColor($r('app.color.orca_grouped'))
  }
}
