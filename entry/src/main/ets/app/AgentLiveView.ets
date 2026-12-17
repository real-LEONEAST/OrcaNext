import { t } from '../ui/models/Localizer';
import { common, wantAgent, WantAgent } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { liveViewManager } from '@kit.LiveViewKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { AgentTarget } from '../rpc/AgentActivity';
import { agentNotifyId, encodeAgentNotifyTarget } from './AgentNotifyHint';

const DOMAIN = 0x0000;
const TAG = 'OrcaNext';
const CAPABILITY = 'SystemCapability.LiveView.LiveViewService';
const LIVE_VIEW_ID = 7311;
// The event must match the scenario approved for the app in AppGallery Connect.
// PROGRESS matches the approved progress scenario for running agent tasks.
const SCENE_EVENT = 'PROGRESS';
// Release builds keep Live View off until the formal AGC permission is approved.
// Node icons are required by the system progress layout; keep them in /resources/rawfile.
const NODE_ICONS: string[] = ['liveview_node_start.png', 'liveview_node_finish.png'];

const NO_RIGHTS = 1003500005;
const DISABLED = 1003500004;
const ALREADY_EXISTS = 1003500006;
const NOT_FOUND = 1003500009;
const ENDED = 1003500010;

export type AgentLiveViewState = 'unsupported' | 'disabled' | 'unentitled' | 'ready' | 'active';

export interface AgentLiveViewSnapshot {
  running: number;
  pending: number;
  target?: AgentTarget;
  foreground: boolean;
}

function errorCode(error: BusinessError): number {
  return typeof error.code === 'number' ? error.code : 0;
}

// Live View is a gated capability: the system must know the API, the app must have the
// AGC live view entitlement for SCENE_EVENT, and the user must leave the live view switch
// on. Every failure degrades to the existing notification + badge path instead of throwing.
export class AgentLiveView {
  // Tests flip this on; release builds keep Live View off until formal AGC approval.
  static featureEnabled = false;
  private readonly context: common.UIAbilityContext;
  private stateValue: AgentLiveViewState;
  private active = false;
  private queue: Promise<void> = Promise.resolve();
  private lastSignature = '';

  private constructor(context: common.UIAbilityContext, state: AgentLiveViewState) {
    this.context = context;
    this.stateValue = state;
  }

  static open(context: common.UIAbilityContext): AgentLiveView {
    let supported = false;
    try {
      supported = canIUse(CAPABILITY);
    } catch {
      supported = false;
    }
    return new AgentLiveView(context, supported ? 'ready' : 'unsupported');
  }

  status(): AgentLiveViewState {
    return this.active ? 'active' : (this.stateValue === 'active' ? 'ready' : this.stateValue);
  }

  statusLabel(): string {
    switch (this.status()) {
      case 'unsupported':
        return t('pres_live_unsupported', '系统不支持');
      case 'disabled':
        return t('pres_live_disabled', '系统开关已关闭');
      case 'unentitled':
        return t('pres_live_unentitled', '未获实况窗权益');
      case 'active':
        return t('pres_live_active', '展示中');
      default:
        return t('pres_live_ready', '已就绪');
    }
  }

  sync(snapshot: AgentLiveViewSnapshot): Promise<void> {
    const running = Math.max(0, Math.floor(snapshot.running));
    const pending = Math.max(0, Math.floor(snapshot.pending));
    if (running + pending === 0) {
      return this.stop();
    }
    if (this.stateValue === 'unsupported' || this.stateValue === 'unentitled' ||
      this.stateValue === 'disabled') {
      return this.queue;
    }
    if (!this.active && !snapshot.foreground) {
      return this.queue;
    }
    const target = snapshot.target;
    const signature = running + '/' + pending + '/' + (target ? encodeAgentNotifyTarget(target) : '');
    if (this.active && signature === this.lastSignature) {
      return this.queue;
    }
    this.queue = this.queue.then(async () => {
      await this.apply(running, pending, target, snapshot.foreground, signature);
    }).catch((error: BusinessError) => {
      hilog.warn(DOMAIN, TAG, 'Live view update failed (%{public}d)', errorCode(error));
    });
    return this.queue;
  }

  stop(): Promise<void> {
    if (!this.active) {
      return this.queue;
    }
    this.queue = this.queue.then(async () => {
      if (!this.active) {
        return;
      }
      try {
        await liveViewManager.stopLiveView(this.stopView());
      } catch (error) {
        this.noteFailure(error as BusinessError, 'stop');
      }
      this.active = false;
      this.lastSignature = '';
      if (this.stateValue === 'active') {
        this.stateValue = 'ready';
      }
    }).catch((error: BusinessError) => {
      hilog.warn(DOMAIN, TAG, 'Live view stop failed (%{public}d)', errorCode(error));
    });
    return this.queue;
  }

  private async apply(running: number, pending: number, target: AgentTarget | undefined, foreground: boolean,
    signature: string): Promise<void> {
    if (this.stateValue === 'unsupported' || this.stateValue === 'unentitled' ||
      this.stateValue === 'disabled') {
      return;
    }
    if (!this.active && !foreground) {
      return;
    }
    if (!this.active) {
      if (!(await this.switchOn())) {
        return;
      }
      const view = await this.build(running, pending, target);
      try {
        await liveViewManager.startLiveView(view);
        this.markActive(signature);
        return;
      } catch (error) {
        const err = error as BusinessError;
        if (this.noteFailure(err, 'start')) {
          return;
        }
        if (errorCode(err) !== ALREADY_EXISTS) {
          return;
        }
      }
      try {
        await liveViewManager.updateLiveView(view);
        this.markActive(signature);
      } catch (error) {
        const err = error as BusinessError;
        if (!this.noteFailure(err, 'restart')) {
          this.active = false;
          this.lastSignature = '';
        }
      }
      return;
    }
    const view = await this.build(running, pending, target);
    try {
      await liveViewManager.updateLiveView(view);
      this.lastSignature = signature;
    } catch (error) {
      const err = error as BusinessError;
      if (this.noteFailure(err, 'update')) {
        return;
      }
      const code = errorCode(err);
      if (code === NOT_FOUND || code === ENDED) {
        this.active = false;
        this.lastSignature = '';
      }
    }
  }

  private async switchOn(): Promise<boolean> {
    let enabled = false;
    try {
      enabled = await liveViewManager.isLiveViewEnabled();
    } catch (error) {
      hilog.warn(DOMAIN, TAG, 'Unable to read live view switch (%{public}d)',
        errorCode(error as BusinessError));
      return false;
    }
    if (!enabled) {
      this.stateValue = 'disabled';
      return false;
    }
    return true;
  }

  private markActive(signature: string): void {
    this.active = true;
    this.stateValue = 'active';
    this.lastSignature = signature;
  }

  // Returns true when the failure changes the overall state and the caller must stop.
  private noteFailure(error: BusinessError, stage: string): boolean {
    const code = errorCode(error);
    if (code === NO_RIGHTS) {
      this.stateValue = 'unentitled';
      this.active = false;
      this.lastSignature = '';
      hilog.info(DOMAIN, TAG, 'Live view rights are not granted; falling back to notifications');
      return true;
    }
    if (code === DISABLED) {
      this.stateValue = 'disabled';
      this.active = false;
      this.lastSignature = '';
      return true;
    }
    hilog.debug(DOMAIN, TAG, 'Live view %{public}s failed (%{public}d)', stage, code);
    return false;
  }

  private async build(running: number, pending: number, target: AgentTarget | undefined):
    Promise<liveViewManager.LiveView> {
    const title = pending > 0 ? t('pres_live_title_pending', 'Agent 需要你处理') : t('pres_live_title_running', 'Agent 正在运行');
    const summary = pending > 0 ? pending + ' 个待处理 · ' + running + ' 个运行中' : running + ' 个运行中';
    const clickAction = await this.clickAction(target);
    const progress = pending > 0 ? 60 : Math.min(90, 20 + running * 10);
    const capsule: liveViewManager.ProgressCapsule = {
      type: liveViewManager.CapsuleType.CAPSULE_TYPE_PROGRESS,
      status: 1,
      icon: 'liveview_capsule.png',
      max: 100,
      progress,
      content: summary,
      backgroundColor: pending > 0 ? '#FFF0F4FF' : '#FFEAF7EE'
    };
    const layout: liveViewManager.ProgressLayout = {
      layoutType: liveViewManager.LayoutType.LAYOUT_TYPE_PROGRESS,
      progress,
      color: pending > 0 ? '#FF0A59F7' : '#FF2E7D32',
      backgroundColor: '#19000000',
      lineType: liveViewManager.LineType.LINE_TYPE_DOTTED_LINE,
      nodeIcons: NODE_ICONS
    };
    const primary: liveViewManager.PrimaryData = {
      title,
      content: [{ text: summary }],
      keepTime: 0,
      clickAction,
      layoutData: layout
    };
    const view: liveViewManager.LiveView = {
      id: LIVE_VIEW_ID,
      event: SCENE_EVENT,
      isMute: true,
      liveViewData: { primary, capsule }
    };
    return view;
  }

  private stopView(): liveViewManager.LiveView {
    const view: liveViewManager.LiveView = {
      id: LIVE_VIEW_ID,
      event: SCENE_EVENT,
      isMute: true,
      liveViewData: { primary: { title: t('pres_live_idle', 'Agent 已空闲'), keepTime: 0 } }
    };
    return view;
  }

  private async clickAction(target: AgentTarget | undefined): Promise<WantAgent> {
    const parameters: Record<string, Object> = {};
    if (target) {
      parameters['orcanextAgent'] = encodeAgentNotifyTarget(target);
    }
    const info: wantAgent.WantAgentInfo = {
      wants: [{
        bundleName: this.context.abilityInfo.bundleName,
        abilityName: this.context.abilityInfo.name,
        parameters
      }],
      actionType: wantAgent.OperationType.START_ABILITY,
      requestCode: target ? agentNotifyId(target) : LIVE_VIEW_ID,
      actionFlags: [wantAgent.WantAgentFlags.UPDATE_PRESENT_FLAG]
    };
    return await wantAgent.getWantAgent(info);
  }
}
