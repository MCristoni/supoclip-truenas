// Applied inside the frontend image at build time (see setup.sh), so the git checkout in src/
// stays clean. Fails the build if upstream changed the code it rewrites.
//
// Editor half of patches/backend/caption_pauses.py: a caption line also breaks after a pause
// longer than 1 s, so a line never shows words that are spoken much later.
const fs = require("fs");

const path = "/app/src/lib/editor/document.ts";
const old = `export function captionGroups(words: CaptionWord[], count: number) {
  const groups: CaptionWord[][] = [];
  for (let i = 0; i < words.length; i += count)
    groups.push(words.slice(i, i + count));
  return groups;
}`;
const replacement = `export const CAPTION_MAX_GAP_SECONDS = 1.0;
export function captionGroups(words: CaptionWord[], count: number) {
  const groups: CaptionWord[][] = [];
  for (const word of words) {
    const line = groups.at(-1);
    if (!line || line.length >= count || word.start - line[line.length - 1].end > CAPTION_MAX_GAP_SECONDS)
      groups.push([word]);
    else line.push(word);
  }
  return groups;
}`;

const src = fs.readFileSync(path, "utf8");
if (src.split(old).length !== 2) {
  console.error("caption_pauses: document.ts changed upstream; update the patch");
  process.exit(1);
}
fs.writeFileSync(path, src.replace(old, replacement));
console.log("caption_pauses: patched", path);
