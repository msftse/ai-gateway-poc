"""
AI Gateway Chat App v1.3
Run: python3 app.py
Open: http://localhost:5001
"""
import os, json, urllib.request, ssl, time
from flask import Flask, request, jsonify, send_from_directory

app = Flask(__name__, static_folder=".", static_url_path="")

GATEWAY_URL = os.environ.get("GATEWAY_URL", "http://localhost:8080")
API_KEY = os.environ.get("API_KEY", "")
TEAM_ID = os.environ.get("TEAM_ID", "team-alpha")
MODEL = os.environ.get("MODEL", "gpt-5-mini")
API_VERSION = "2024-12-01-preview"
CTX = ssl.create_default_context()
VERSION = "1.3"


@app.route("/")
def index():
    return send_from_directory(".", "index.html")


@app.route("/version")
def version():
    return jsonify({"version": VERSION})


@app.route("/chat", methods=["POST"])
def chat():
    body = request.json
    messages = body.get("messages", [])
    team = body.get("team", TEAM_ID)
    model = body.get("model", MODEL)

    url = f"{GATEWAY_URL}/openai/deployments/{model}/chat/completions?api-version={API_VERSION}"
    payload = json.dumps({"messages": messages, "max_completion_tokens": 4000}).encode()
    headers = {
        "api-key": API_KEY,
        "Content-Type": "application/json",
        "x-team-id": team,
    }

    req = urllib.request.Request(url, payload, headers=headers)
    start = time.time()
    try:
        with urllib.request.urlopen(req, timeout=60, context=CTX) as resp:
            elapsed = time.time() - start
            data = json.loads(resp.read())
            content = data["choices"][0]["message"]["content"] or "(model used reasoning tokens — no visible text output)"
            usage = data.get("usage", {})
            remaining = resp.headers.get("x-ratelimit-remaining-tokens", "n/a")
            backend = resp.headers.get("x-ms-region", "")
            cached = elapsed < 1.0
            return jsonify({
                "reply": content,
                "model": data.get("model", model),
                "tokens": usage,
                "remaining_tokens": remaining,
                "backend": backend,
                "status": resp.status,
                "cached": cached,
                "elapsed": round(elapsed, 1),
            })
    except urllib.error.HTTPError as e:
        elapsed = time.time() - start
        error_body = e.read().decode()
        try:
            error_json = json.loads(error_body)
            msg = error_json.get("message", error_json.get("error", {}).get("message", error_body))
        except Exception:
            msg = error_body
        return jsonify({"reply": None, "error": msg, "status": e.code, "elapsed": round(elapsed, 1)}), e.code


if __name__ == "__main__":
    print(f"\n  AI Gateway Chat v{VERSION}")
    print(f"  Model:    {MODEL}")
    print(f"  Team:     {TEAM_ID}")
    print(f"  Open:     http://localhost:5001\n")
    app.run(host="0.0.0.0", port=5001, debug=False)
