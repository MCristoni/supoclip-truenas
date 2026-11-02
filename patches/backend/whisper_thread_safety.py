# Applied inside the backend image at build time (see setup.sh), so the git checkout in src/
# stays clean. Fails the build if upstream changed the code it rewrites.
#
# The worker runs up to 4 jobs at once (arq max_jobs = 4) and they share one cached Whisper
# model. openai-whisper isn't thread-safe: word alignment registers forward hooks on the
# decoder's cross-attention, concurrent runs trip over each other ("The size of tensor a (27)
# must match the size of tensor b (24)"), and a run that fails mid-alignment leaves its hooks
# behind, so every later transcription dies with "'NoneType' object is not subscriptable"
# until the worker restarts.
from pathlib import Path

path = Path("/app/src/media/transcription.py")
src = path.read_text()

call = "    return model.transcribe(str(audio_path), word_timestamps=True, language=whisper_language)\n"
anchor = "from pathlib import Path\n"
if src.count(call) != 1 or src.count(anchor) < 1:
    raise SystemExit("whisper_thread_safety: transcription.py changed upstream; update the patch")

src = src.replace(
    anchor,
    anchor + "import threading\n\n_WHISPER_LOCK = threading.Lock()\n",
    1,
)
src = src.replace(
    call,
    "    with _WHISPER_LOCK:\n"
    "        # Drop alignment hooks a failed run may have left on the shared model.\n"
    "        for block in model.decoder.blocks:\n"
    "            block.cross_attn._forward_hooks.clear()\n"
    "        return model.transcribe(str(audio_path), word_timestamps=True, language=whisper_language)\n",
)
path.write_text(src)
print("whisper_thread_safety: patched", path)
