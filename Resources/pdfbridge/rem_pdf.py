"""Rem ↔ pdf2zh_next (BabelDOC) bridge: translate one PDF, report progress as JSON lines on stdout.

usage: python rem_pdf.py INPUT.pdf OUTDIR [--model M] [--pages P] [--no-dual] [--no-mono] [--no-glossary]
env:   REM_DEEPSEEK_KEY  API key (passed in the environment, never on a command line)
       REM_DEEPSEEK_IP   optional: preferred api.deepseek.com address (see sitecustomize.py)

stdout lines: {"type":"progress","stage":…,"percent":…}
              {"type":"finish","mono":…,"dual":…,"seconds":…,"usage":{…}}
              {"type":"error","message":…}
"""
import asyncio
import json
import logging
import os
import sys

os.setpgrp()  # own process group: Rem can stop us together with BabelDOC's worker process


def emit(**obj):
    sys.stdout.write(json.dumps(obj, ensure_ascii=False) + "\n")
    sys.stdout.flush()


def main() -> int:
    args = sys.argv[1:]
    if len(args) < 2:
        emit(type="error", message="usage: rem_pdf.py INPUT OUTDIR [options]")
        return 2
    inp, outdir, opts = args[0], args[1], args[2:]
    key = os.environ.get("REM_DEEPSEEK_KEY", "")
    if not key:
        emit(type="error", message="缺少 DeepSeek API Key")
        return 2

    def opt(name, default=None):
        return opts[opts.index(name) + 1] if name in opts and opts.index(name) + 1 < len(opts) else default

    model = opt("--model", "deepseek-v4-flash")
    # pdf2zh_next only sends "thinking: disabled" for model names starting with "deepseek-v4-"
    if not model.startswith("deepseek-v4-"):
        model = "deepseek-v4-flash"
    argv = ["pdf2zh_next", inp, "--deepseek", "--deepseek-api-key", key, "--deepseek-model", model,
            "--deepseek-thinking-mode", "disabled", "--lang-in", "en", "--lang-out", "zh",
            "--output", outdir, "--qps", "8"]
    if opt("--pages"):
        argv += ["--pages", opt("--pages")]
    for flag in ("--no-dual", "--no-mono"):
        if flag in opts:
            argv.append(flag)
    if "--no-glossary" in opts:
        argv.append("--no-auto-extract-glossary")

    logging.basicConfig(level=logging.WARNING, stream=sys.stderr)
    emit(type="progress", stage="准备", percent=0)
    from pdf2zh_next.config import ConfigManager
    from pdf2zh_next.high_level import do_translate_async_stream
    import babeldoc.assets.assets

    sys.argv = argv                     # the key lives only inside this process
    settings = ConfigManager().initialize_config()
    settings.basic.input_files = set()
    babeldoc.assets.assets.warmup()     # fast when the models/fonts are already cached

    async def run() -> int:
        last = (None, -1.0)
        async for ev in do_translate_async_stream(settings, inp):
            t = ev.get("type")
            if t in ("progress_start", "progress_update", "progress_end"):
                stage, pct = ev.get("stage"), round(float(ev.get("overall_progress", 0)), 1)
                if stage != last[0] or pct - last[1] >= 0.5:
                    last = (stage, pct)
                    emit(type="progress", stage=stage, percent=pct,
                         current=ev.get("stage_current"), total=ev.get("stage_total"))
            elif t == "finish":
                r = ev["translate_result"]
                emit(type="finish", mono=str(r.mono_pdf_path or ""), dual=str(r.dual_pdf_path or ""),
                     seconds=round(float(r.total_seconds or 0), 1), usage=ev.get("token_usage") or {},
                     model=model)
                return 0
            elif t == "error":
                emit(type="error", message=str(ev.get("error", "未知错误")), details=str(ev.get("details", ""))[:800])
                return 1
        emit(type="error", message="翻译意外结束")
        return 1

    try:
        return asyncio.run(run())
    except Exception as e:  # noqa: BLE001 — report everything to Rem
        emit(type="error", message=f"{type(e).__name__}: {e}")
        return 1


if __name__ == "__main__":
    sys.exit(main())
