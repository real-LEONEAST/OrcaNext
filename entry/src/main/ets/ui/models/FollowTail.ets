export class FollowTail {
  private following = true;
  private userScrolling = false;
  private timer = -1;

  get enabled(): boolean {
    return this.following;
  }

  pause(): void {
    this.following = false;
    this.userScrolling = false;
    this.cancel();
  }

  userScroll(): void {
    this.pause();
    this.userScrolling = true;
  }

  scrollStopped(atEnd: boolean): void {
    if (this.userScrolling) {
      this.following = atEnd;
      this.userScrolling = false;
    }
  }

  resume(): void {
    this.following = true;
    this.userScrolling = false;
    this.cancel();
  }

  schedule(scroll: () => void): void {
    if (!this.following || this.timer !== -1) {
      return;
    }
    this.timer = setTimeout(() => {
      this.timer = -1;
      if (this.following) {
        scroll();
      }
    }, 32);
  }

  cancel(): void {
    clearTimeout(this.timer);
    this.timer = -1;
  }
}

export function isUserScroll(source: ScrollSource): boolean {
  return source === ScrollSource.DRAG || source === ScrollSource.FLING || source === ScrollSource.OTHER_USER_INPUT ||
    source === ScrollSource.SCROLL_BAR || source === ScrollSource.SCROLL_BAR_FLING;
}

// The trailing zero-height item makes even an oversized final message start at its end.
export function chatTailIndex(messages: number, historyButton: boolean, historyError: boolean): number {
  return messages + (historyButton ? 1 : 0) + (historyError ? 1 : 0);
}
