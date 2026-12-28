import os

from flask import Flask, jsonify

app = Flask(__name__)


@app.get("/")
def home():
    return (
        "<h1>Azure learning app</h1>"
        "<p>Deployed with Terraform and GitHub Actions.</p>"
        '<p><a href="/health">Health check</a></p>'
    )


@app.get("/health")
def health():
    return jsonify(status="ok")


if __name__ == "__main__":
    app.run(host="127.0.0.1", port=int(os.environ.get("PORT", "8000")))
