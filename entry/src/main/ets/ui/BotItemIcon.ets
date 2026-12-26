export function botItemGlyph(kind: string): Resource {
  switch (kind) {
    case 'answered':
    case 'commented': return $r('app.media.ui_message_circle');
    case 'linked': return $r('app.media.ui_link');
    case 'edited': return $r('app.media.ui_pencil');
    case 'working': return $r('app.media.ui_progress_ring');
    case 'planned': return $r('app.media.ui_circle');
    case 'done': return $r('app.media.ui_check_circle');
    case 'canceled': return $r('app.media.ui_x_circle');
    case 'waiting': return $r('app.media.ui_pause');
    case 'needs_you': return $r('app.media.ui_help_circle');
    default: return $r('app.media.ui_clipboard_list');
  }
}

export function botItemTint(kind: string): Resource {
  switch (kind) {
    case 'working': return $r('app.color.orca_status_working');
    case 'done': return $r('app.color.orca_status_done');
    case 'needs_you': return $r('app.color.orca_status_question');
    default: return $r('app.color.orca_muted');
  }
}
