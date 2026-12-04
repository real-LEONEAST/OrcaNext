export const DISCLOSURE_GAP = 5;

export function disclosureDirection(expanded: boolean): string {
  return expanded ? 'down' : 'right';
}

export function transcriptGap(previousKind: string, nextKind: string): number {
  return previousKind && nextKind && previousKind !== 'markdown' && nextKind !== 'markdown' ? DISCLOSURE_GAP : 16;
}

export function canSendDraft(writable: boolean, blocked: boolean, text: string, attachments: number): boolean {
  return writable && !blocked && (text.trim().length > 0 || attachments > 0);
}

export function isDetailSelected(visible: boolean, host: string, selectedHost: string, id: string,
  selectedId: string): boolean {
  return visible && host.length > 0 && host === selectedHost && id.length > 0 && id === selectedId;
}
