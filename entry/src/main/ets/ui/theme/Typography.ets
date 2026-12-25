// Official Orca mobile typography scale (aHt + chat/composer refinements).
// Pure TypeScript constants so both ArkUI components and Node unit tests can consume them directly.

export interface TypographySpec {
  fontSize: number;
  lineHeight: number;
  fontWeight: number;
  letterSpacing: number;
  tabularNums: boolean;
  mono: boolean;
}

// HarmonyOS Text.fontFeature() is available since API 12 (safe on compatibleSdkVersion 5.0.1(13)).
export const TABULAR_NUMS_FEATURE = '"tnum" 1';
export const NORMAL_FONT_FEATURE = 'normal';
export const MONO_FONT_FAMILY = 'monospace';

function spec(
  fontSize: number,
  lineHeight: number,
  fontWeight: number = 400,
  letterSpacing: number = 0,
  tabularNums: boolean = false,
  mono: boolean = false
): TypographySpec {
  return { fontSize, lineHeight, fontWeight, letterSpacing, tabularNums, mono };
}

export const PAGE_TITLE: TypographySpec = spec(25, 31, 700, -0.3);
export const HOME_TITLE: TypographySpec = spec(23, 27, 600, -0.35);
export const DETAIL_TITLE: TypographySpec = spec(19, 25, 600, -0.2);
export const NAV_TITLE: TypographySpec = spec(17, 21, 600);
export const NAV_SUBTITLE: TypographySpec = spec(13, 17, 400);
export const NAV_ACTION: TypographySpec = spec(17, 21, 400);
export const SECTION_HEADER: TypographySpec = spec(14, 19, 500);
export const SECTION_PROMINENT: TypographySpec = spec(17, 23, 600);
export const ROW_TITLE: TypographySpec = spec(16, 21, 400);
export const ROW_TITLE_MEDIUM: TypographySpec = spec(16, 21, 500);
export const ROW_SUBTITLE: TypographySpec = spec(14, 19, 400);
export const ROW_VALUE: TypographySpec = spec(16, 21, 400);
export const META: TypographySpec = spec(13, 17, 400, 0, true);
export const BODY: TypographySpec = spec(16, 23, 400);
export const CHAT_BODY: TypographySpec = spec(17, 24, 400);
export const CHAT_H1: TypographySpec = spec(21, 27, 600, -0.2);
export const CHAT_H2: TypographySpec = spec(19, 25, 600, -0.15);
export const CHAT_H3: TypographySpec = spec(17, 23, 600);
export const CHAT_ROW: TypographySpec = spec(15, 21, 400);
export const CHAT_META: TypographySpec = spec(14, 19, 400);
export const CHAT_AUTHOR: TypographySpec = spec(14, 19, 600);
export const FOOTNOTE: TypographySpec = spec(14, 19, 400);
export const BADGE: TypographySpec = spec(11, 13, 600, 0.1);
export const COUNT_BADGE: TypographySpec = spec(12, 16, 500, 0, true);
export const TAB_LABEL: TypographySpec = spec(11, 13, 500);
export const BUTTON: TypographySpec = spec(16, 21, 600);
export const BUTTON_COMPACT: TypographySpec = spec(14, 19, 600);
export const FIELD: TypographySpec = spec(17, 23, 400);
export const MESSAGE_INPUT: TypographySpec = spec(16, 22, 400);
export const CODE: TypographySpec = spec(15, 21, 400, 0, false, true);
export const CODE_DENSE: TypographySpec = spec(13, 19, 400, 0, false, true);
export const EMPTY_TITLE: TypographySpec = spec(18, 23, 600, -0.2);
export const EMPTY_BODY: TypographySpec = spec(16, 21, 400);

export interface TypographyCatalog {
  pageTitle: TypographySpec;
  homeTitle: TypographySpec;
  detailTitle: TypographySpec;
  navTitle: TypographySpec;
  navSubtitle: TypographySpec;
  navAction: TypographySpec;
  sectionHeader: TypographySpec;
  sectionProminent: TypographySpec;
  rowTitle: TypographySpec;
  rowTitleMedium: TypographySpec;
  rowSubtitle: TypographySpec;
  rowValue: TypographySpec;
  meta: TypographySpec;
  body: TypographySpec;
  chatBody: TypographySpec;
  chatH1: TypographySpec;
  chatH2: TypographySpec;
  chatH3: TypographySpec;
  chatRow: TypographySpec;
  chatMeta: TypographySpec;
  chatAuthor: TypographySpec;
  footnote: TypographySpec;
  badge: TypographySpec;
  countBadge: TypographySpec;
  tabLabel: TypographySpec;
  button: TypographySpec;
  buttonCompact: TypographySpec;
  field: TypographySpec;
  messageInput: TypographySpec;
  code: TypographySpec;
  codeDense: TypographySpec;
  emptyTitle: TypographySpec;
  emptyBody: TypographySpec;
}

export const TYPOGRAPHY: TypographyCatalog = {
  pageTitle: PAGE_TITLE,
  homeTitle: HOME_TITLE,
  detailTitle: DETAIL_TITLE,
  navTitle: NAV_TITLE,
  navSubtitle: NAV_SUBTITLE,
  navAction: NAV_ACTION,
  sectionHeader: SECTION_HEADER,
  sectionProminent: SECTION_PROMINENT,
  rowTitle: ROW_TITLE,
  rowTitleMedium: ROW_TITLE_MEDIUM,
  rowSubtitle: ROW_SUBTITLE,
  rowValue: ROW_VALUE,
  meta: META,
  body: BODY,
  chatBody: CHAT_BODY,
  chatH1: CHAT_H1,
  chatH2: CHAT_H2,
  chatH3: CHAT_H3,
  chatRow: CHAT_ROW,
  chatMeta: CHAT_META,
  chatAuthor: CHAT_AUTHOR,
  footnote: FOOTNOTE,
  badge: BADGE,
  countBadge: COUNT_BADGE,
  tabLabel: TAB_LABEL,
  button: BUTTON,
  buttonCompact: BUTTON_COMPACT,
  field: FIELD,
  messageInput: MESSAGE_INPUT,
  code: CODE,
  codeDense: CODE_DENSE,
  emptyTitle: EMPTY_TITLE,
  emptyBody: EMPTY_BODY
};

export function fontFeatureFor(style: TypographySpec): string {
  return style.tabularNums ? TABULAR_NUMS_FEATURE : NORMAL_FONT_FEATURE;
}

export function lineHeightFp(style: TypographySpec): string {
  return `${style.lineHeight}fp`;
}
