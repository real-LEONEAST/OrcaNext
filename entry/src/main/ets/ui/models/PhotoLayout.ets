import type { ChatMediaRef, ChatSection } from './ChatMarkdown';
import { allowedChatImageSource } from './ChatImageReads';

export interface PhotoGallery {
  images: ChatMediaRef[];
  index: number;
}

// The tapped section, not its path, identifies an occurrence in this message.
export function photoGallery(sections: ChatSection[], tapped: number): PhotoGallery | undefined {
  const images: ChatMediaRef[] = [];
  let index = -1;
  sections.forEach((section, position) => {
    const media = section.media;
    if (media?.kind !== 'image' || !allowedChatImageSource(media.source)) return;
    if (position === tapped) index = images.length;
    images.push({ kind: 'image', source: media.source, title: media.title,
      allowOutsideWorktree: media.allowOutsideWorktree === true });
  });
  return index < 0 ? undefined : { images, index };
}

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
