#!/usr/bin/env bash
# Makes www.instagram.com and www.tiktok.com the model page of the UI tests, on this runner and in the Simulator $1 only.
# Needs sudo, so it is for a CI runner. Never run it on a computer of a person.
set -euo pipefail
[ "${GITHUB_ACTIONS:-}" = true ] || { echo "only on a GitHub runner"; exit 1; }
UDID="$1"
HERE=$(cd "$(dirname "$0")" && pwd)
DIR=$(mktemp -d)
cd "$DIR"

openssl req -x509 -newkey rsa:2048 -nodes -days 30 -keyout ca.key -out ca.pem -subj "/CN=NoScroll UI test" \
  -config <(printf '[req]\ndistinguished_name=d\nx509_extensions=v\n[d]\n[v]\nbasicConstraints=critical,CA:TRUE\nkeyUsage=critical,keyCertSign\nsubjectKeyIdentifier=hash\n') 2>/dev/null
openssl req -newkey rsa:2048 -nodes -keyout site.key -out site.csr -subj "/CN=www.instagram.com" 2>/dev/null
openssl x509 -req -in site.csr -CA ca.pem -CAkey ca.key -CAcreateserial -days 30 -sha256 -out site.pem \
  -extfile <(printf 'subjectAltName=DNS:www.instagram.com,DNS:instagram.com,DNS:www.tiktok.com\nextendedKeyUsage=serverAuth\nbasicConstraints=CA:FALSE\n') 2>/dev/null
xcrun simctl keychain "$UDID" add-root-cert ca.pem

printf '127.0.0.1 www.instagram.com instagram.com www.tiktok.com\n::1 www.instagram.com instagram.com www.tiktok.com\n' | sudo tee -a /etc/hosts > /dev/null
sudo dscacheutil -flushcache
sudo killall -HUP mDNSResponder || true

sudo nohup python3 "$HERE/fake-instagram.py" "$HERE/../../ios/UITests/instagram-model.html" "$DIR/site.pem" "$DIR/site.key" "${TROUBLE:-}" \
  > "${LOG:-fake-instagram.log}" 2>&1 &
for _ in $(seq 40); do
  if curl -s --cacert ca.pem https://www.instagram.com/ | grep -q "A MODEL of Instagram"; then
    echo "www.instagram.com is the model page now"
    exit 0
  fi
  sleep 1
done
echo "::error::the model page does not answer"; exit 1
