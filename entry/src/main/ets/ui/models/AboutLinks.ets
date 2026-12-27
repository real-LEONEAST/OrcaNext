export interface LinkCompletionCallbacks {
  onSuccess: () => void;
  onFailure: (message: string) => void;
}

export interface LinkOpenOptions {
  appLinkingOnly: boolean;
  hideFailureTipDialog?: boolean;
  completionHandler?: LinkCompletionCallbacks;
}

export interface LinkHost {
  canOpenLink: (link: string) => boolean;
  openDeepLink: (link: string, options: LinkOpenOptions) => Promise<void>;
  openWeb: (uri: string) => Promise<void>;
  sdkApiVersion: number;
  isActive: () => boolean;
  reportFailure: () => void;
}

export const API_SILENT_OPEN_LINK = 21;

export function buildOpenLinkOptions(
  sdkApiVersion: number,
  completionHandler: LinkCompletionCallbacks
): LinkOpenOptions {
  const options: LinkOpenOptions = { appLinkingOnly: false };
  if (sdkApiVersion >= API_SILENT_OPEN_LINK) {
    options.hideFailureTipDialog = true;
    options.completionHandler = completionHandler;
  }
  return options;
}

export function isUserCancelled(message: string): boolean {
  const lower = message.toLowerCase();
  return lower.includes('refused redirection') ||
    lower.includes('closed the implicit startup picker') ||
    lower.includes('closed the app clone picker');
}

export class AboutLinkAttempt {
  private host: LinkHost;
  private deepLink: string;
  private fallbackUrl: string;
  private fallbackStarted: boolean = false;
  private completed: boolean = false;
  private reported: boolean = false;

  constructor(host: LinkHost, deepLink: string, fallbackUrl: string) {
    this.host = host;
    this.deepLink = deepLink;
    this.fallbackUrl = fallbackUrl;
  }

  private active(): boolean {
    return this.host.isActive();
  }

  private async fallbackOnce(): Promise<void> {
    if (this.fallbackStarted || !this.active()) return;
    this.fallbackStarted = true;
    try {
      await this.host.openWeb(this.fallbackUrl);
    } catch {
      this.reportOnce();
    }
  }

  private reportOnce(): void {
    if (this.reported || !this.active()) return;
    this.reported = true;
    this.host.reportFailure();
  }

  private handleSuccess(): void {
    if (!this.active()) return;
    this.completed = true;
  }

  private handleFailure(message: string): void {
    if (this.completed || !this.active()) return;
    if (isUserCancelled(message)) {
      this.completed = true;
      return;
    }
    this.fallbackOnce();
  }

  private rejectionMessage(error: Object): string {
    return error instanceof Error ? error.message : '';
  }

  async run(): Promise<void> {
    if (!this.active()) return;
    let available = false;
    try {
      available = this.host.canOpenLink(this.deepLink);
    } catch {
      available = false;
    }
    if (!this.active()) return;
    if (!available) {
      await this.fallbackOnce();
      return;
    }
    const callbacks: LinkCompletionCallbacks = {
      onSuccess: () => {
        this.handleSuccess();
      },
      onFailure: (message: string) => {
        this.handleFailure(message);
      }
    };
    const options = buildOpenLinkOptions(this.host.sdkApiVersion, callbacks);
    try {
      await this.host.openDeepLink(this.deepLink, options);
    } catch (error) {
      if (!this.active()) return;
      if (isUserCancelled(this.rejectionMessage(error as Object))) {
        this.completed = true;
        return;
      }
      await this.fallbackOnce();
    }
  }
}
