#!/usr/bin/env bash
set -euo pipefail
PROJECT_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$PROJECT_ROOT"

echo "==> Creating Python virtualenv"
python3 -m venv infra-env
source infra-env/bin/activate

echo "==> Installing Python dependencies"
pip install --upgrade pip wheel
pip install -r requirements.txt

echo "==> Generating self-signed TLS certificate"
if [[ ! -f cert.pem ]]; then
  openssl req -x509 -nodes -days 365 -newkey rsa:2048 \
    -keyout key.pem -out cert.pem \
    -subj "/C=IT/CN=$(hostname -I | awk '{print $1}')" 2>/dev/null || \
  openssl req -x509 -nodes -days 365 -newkey rsa:2048 \
    -keyout key.pem -out cert.pem \
    -subj "/C=IT/CN=localhost"
  chmod 600 key.pem
fi

if command -v pre-commit &>/dev/null; then
  pre-commit install
fi
echo "✓ Install complete."
