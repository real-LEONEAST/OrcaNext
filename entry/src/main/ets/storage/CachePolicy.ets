// Limits include the sealed envelope. History reads are independent of local retention.
export const CHAT_NETWORK_PAGE_SIZE = 50;
export const CHAT_PERSISTED_ITEM_LIMIT = 200;
export const CHAT_MEMORY_SESSION_LIMIT = 8;
export const CHAT_DISK_SESSION_LIMIT = 24;
export const CHAT_DISK_SESSION_BYTES = 512 * 1024;
export const CHAT_DISK_TOTAL_BYTES = 12 * 1024 * 1024;
export const CACHE_TOTAL_BYTES = 32 * 1024 * 1024;
export const CACHE_AGE_MS = 14 * 86400000;
export const DRAFT_TOTAL_BYTES = 4 * 1024 * 1024;
export const DRAFT_AGE_MS = 30 * 86400000;
export const WRITE_DELAY_MS = 600;
export const PREVIEW_GRACE_MS = 80;
export const ANCHOR_PAGE_LIMIT = 3;
export const PHOTO_BYTES = 160 * 1024;
export const PHOTO_MEMORY_LIMIT = 12;
// Thumbnails share the global encrypted preview budget. Never persist the original upload.
export const AVATAR_EDGE = 128;
export const AVATAR_PNG_BYTES = 96 * 1024;
export const AVATAR_MEMORY_LIMIT = 32;
export const AVATAR_DISK_LIMIT = 64;
export const AVATAR_UPLOAD_BYTES = 2 * 1024 * 1024;
