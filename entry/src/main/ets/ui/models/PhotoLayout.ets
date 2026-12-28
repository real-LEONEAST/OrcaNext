import type { ChatSection } from './ChatMarkdown';

export interface PhotoLayout {
  photos: number[];
  content: number[];
  stack: number[];
}

// Indexes always refer to one projected message. Draw the back layers first.
export function photoLayout(sections: ChatSection[], user: boolean): PhotoLayout {
  const photos: number[] = [];
  const content: number[] = [];
  sections.forEach((section, index) => {
    if (user && (section.image || section.media?.kind === 'image')) photos.push(index);
    else content.push(index);
  });
  return { photos, content, stack: photos.slice(0, 3).reverse() };
}
