"""JARVIS voice engine: Kokoro text-to-speech, fully offline.

Server mode (used by the app):
    python3 -I -B kokoro_server.py MODEL VOICES
    Prints {"ready": true} once the model is loaded, then reads one JSON request
    per line: {"id": 1, "text": "...", "out": "/path.wav", "voice": "bm_daniel",
    "speed": 0.85, "lang": "en-gb"} and answers {"id": 1, "ok": true}.

One-shot mode (used by the build's self-test):
    python3 -I -B kokoro_server.py MODEL VOICES --once "Text" /path/out.wav
"""
import json
import sys


def main() -> int:
    if len(sys.argv) < 3:
        print("usage: kokoro_server.py MODEL VOICES [--once TEXT OUT]", file=sys.stderr)
        return 2
    model, voices = sys.argv[1], sys.argv[2]

    import soundfile as sf
    from kokoro_onnx import Kokoro

    engine = Kokoro(model, voices)

    def render(text, out, voice="bm_daniel", speed=0.85, lang="en-gb"):
        samples, rate = engine.create(text, voice=voice, speed=float(speed), lang=lang)
        sf.write(out, samples, rate)

    if len(sys.argv) >= 6 and sys.argv[3] == "--once":
        render(sys.argv[4], sys.argv[5])
        print("ok")
        return 0

    print(json.dumps({"ready": True}), flush=True)
    for line in sys.stdin:
        line = line.strip()
        if not line:
            continue
        request = {}
        try:
            request = json.loads(line)
            render(request["text"], request["out"], request.get("voice") or "bm_daniel",
                   request.get("speed") or 0.85, request.get("lang") or "en-gb")
            reply = {"id": request.get("id"), "ok": True}
        except Exception as error:  # report and keep serving
            reply = {"id": request.get("id"), "ok": False, "error": str(error)[:300]}
        print(json.dumps(reply), flush=True)
    return 0


if __name__ == "__main__":
    sys.exit(main())
