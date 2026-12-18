#!/bin/bash
# 生成一张本地自签名代码签名证书并导入登录钥匙串。
# 这样重新编译、替换 App 之后，系统里的辅助功能授权不会失效，不用每次重新允许。
set -e
cd "$(dirname "$0")"

CERT_NAME="PS Helper Local Signing"
P12_PASS="pshelper"

if security find-certificate -c "$CERT_NAME" >/dev/null 2>&1; then
    echo "证书 \"$CERT_NAME\" 已存在，跳过创建"
    exit 0
fi

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

openssl req -x509 -newkey rsa:2048 -keyout "$TMP/key.pem" -out "$TMP/cert.pem" \
    -days 3650 -nodes -subj "/CN=${CERT_NAME}" \
    -addext "keyUsage=critical,digitalSignature" \
    -addext "extendedKeyUsage=critical,codeSigning" \
    -addext "basicConstraints=critical,CA:false" >/dev/null 2>&1

openssl pkcs12 -export -inkey "$TMP/key.pem" -in "$TMP/cert.pem" \
    -out "$TMP/cert.p12" -passout "pass:${P12_PASS}" -name "${CERT_NAME}" >/dev/null 2>&1

security import "$TMP/cert.p12" -k "$HOME/Library/Keychains/login.keychain-db" \
    -P "$P12_PASS" -A -T /usr/bin/codesign -T /usr/bin/security

echo "已创建并导入证书：$CERT_NAME"
echo "（私钥只保存在本机登录钥匙串，不会进仓库）"