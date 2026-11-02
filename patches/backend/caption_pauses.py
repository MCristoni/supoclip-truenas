# Applied inside the backend image at build time (see setup.sh), so the git checkout in src/
# stays clean. Fails the build if upstream changed the code it rewrites.
#
# SupoClip cuts captions into lines of N words and ignores pauses, so in sparse speech
# (gameplay) a line can join "...are you?" at 2 s with "Relax!" at 23 s and show "Relax!"
# 21 s early. Lines now also break after a pause. The editor (patches/frontend/caption_pauses.js)
# uses the same rule, so per-line placements keep matching between preview and export.
from pathlib import Path

GAP = "1.0"


def patch(relative, edits):
    path = Path("/app/src") / relative
    src = path.read_text()
    for old, new in edits:
        if src.count(old) != 1:
            raise SystemExit(f"caption_pauses: {relative} changed upstream; update the patch")
        src = src.replace(old, new)
    path.write_text(src)
    print("caption_pauses: patched", path)


patch("media/captions.py", [
    (
        "def split_caption_chunk(",
        "CAPTION_MAX_GAP_SECONDS = " + GAP + "\n"
        "\n"
        "\n"
        "def caption_line_starts(words, size):\n"
        '    """Index where each caption line starts: at most `size` words, and a new line after a pause."""\n'
        "    starts = []\n"
        "    for index, word in enumerate(words):\n"
        "        if (\n"
        "            not starts\n"
        "            or index - starts[-1] >= size\n"
        '            or float(word["start"]) - float(words[index - 1]["end"]) > CAPTION_MAX_GAP_SECONDS\n'
        "        ):\n"
        "            starts.append(index)\n"
        "    return starts\n"
        "\n"
        "\n"
        "def split_caption_chunk(",
    ),
    (
        "    for chunk_start in range(0, len(relevant_words), chunk_size):\n"
        "        chunk_stop = min(len(relevant_words), chunk_start + chunk_size)\n",
        "    line_starts = caption_line_starts(relevant_words, chunk_size)\n"
        "    for line, chunk_start in enumerate(line_starts):\n"
        "        chunk_stop = line_starts[line + 1] if line + 1 < len(line_starts) else len(relevant_words)\n",
    ),
    (
        "        placement = (caption_placements[chunk_start // chunk_size]\n"
        "                     if caption_placements and chunk_start // chunk_size < len(caption_placements) else None)\n",
        "        line = sum(1 for s in line_starts if s <= chunk_start) - 1\n"
        "        placement = (caption_placements[line]\n"
        "                     if caption_placements and line < len(caption_placements) else None)\n",
    ),
])

patch("editor_document.py", [
    (
        "    for index in range(0, len(words), style.wordsPerLine):\n"
        "        group = words[index:index + style.wordsPerLine]\n",
        "    from .media.captions import caption_line_starts\n"
        "    line_starts = caption_line_starts(words, style.wordsPerLine)\n"
        "    for line, index in enumerate(line_starts):\n"
        "        group = words[index:line_starts[line + 1] if line + 1 < len(line_starts) else len(words)]\n",
    ),
])

patch("services/editor_service.py", [
    (
        "    for index in range(0, len(mapped), document.captions.wordsPerLine):\n"
        "        placement = document.captionTransforms.get(caption_key(document, mapped[index:index + document.captions.wordsPerLine]))\n",
        "    from ..media.captions import caption_line_starts\n"
        "    line_starts = caption_line_starts(mapped, document.captions.wordsPerLine)\n"
        "    for line, index in enumerate(line_starts):\n"
        "        stop = line_starts[line + 1] if line + 1 < len(line_starts) else len(mapped)\n"
        "        placement = document.captionTransforms.get(caption_key(document, mapped[index:stop]))\n",
    ),
])
