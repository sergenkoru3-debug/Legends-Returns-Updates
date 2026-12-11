#!/usr/bin/env bash
# One-time activation in the Hetzner browser console. No PowerShell or uploads.
set -Eeuo pipefail
umask 077
if ((EUID != 0)); then
    echo "Bitte als root in der Hetzner-Konsole ausführen." >&2
    exit 2
fi
root=/opt/legends-returns
repo=sergenkoru3-debug/Legends-Returs-Pixel-Art
tag=legends-server-bootstrap-v1
unit=legends-returns-update.timer
if systemctl is-enabled --quiet "$unit" 2>/dev/null; then
    echo "Automatische Serverupdates sind bereits eingerichtet."
    exit 0
fi
[[ -L "$root/current" && -f /etc/systemd/system/legends-returns.service ]] || {
    echo "Der bestehende Legends-Returns-Server wurde nicht gefunden." >&2
    exit 2
}
if ! command -v jq >/dev/null; then
    apt-get update -q
    apt-get install -y --no-install-recommends jq
fi
read -rsp 'GitHub-Lese-Token für das private Legends-Returns-Repository: ' lr_token
printf '\n'
[[ $lr_token =~ ^[a-zA-Z0-9_]{12,256}$ ]] || { echo "Das Tokenformat ist ungültig." >&2; exit 2; }
stage=$(mktemp -d)
trap 'rm -rf -- "$stage"; unset lr_token' EXIT
api="https://api.github.com/repos/$repo"
request() {
    printf 'Authorization: Bearer %s\n' "$lr_token" |
      curl --fail --silent --show-error --location --proto '=https' --proto-redir '=https' \
           --connect-timeout 10 --max-time 180 --header @- "$@"
}
release=$(request --max-filesize 5000000 -H 'Accept: application/vnd.github+json' "$api/releases/tags/$tag")
asset_data=$(jq -er '[.assets[] | select(.name=="server-bootstrap.zip")] | if length==1 then .[0] | [.id,.digest] | @tsv else error("Invalid bootstrap release") end' <<< "$release")
IFS=$'\t' read -r asset digest <<< "$asset_data"
[[ $asset =~ ^[0-9]+$ && $digest =~ ^sha256:[a-f0-9]{64}$ ]]
request --max-filesize 100000000 -H 'Accept: application/octet-stream' "$api/releases/assets/$asset" -o "$stage/bootstrap.zip"
printf '%s  %s\n' "${digest#sha256:}" "$stage/bootstrap.zip" | sha256sum --check --status
for file in server.x86_64 install-lobby-update.sh update_server.sh legends-returns-update.service legends-returns-update.timer; do
    [[ $(unzip -Z -1 "$stage/bootstrap.zip" | awk -v file="$file" '$0==file { n++ } END { print n+0 }') == 1 ]]
    unzip -p "$stage/bootstrap.zip" "$file" > "$stage/$file"
done
echo "Die einmalige Aktivierung startet den Spielserver neu. Spätere Updates warten automatisch."
read -rp 'Läuft gerade keine Partie? Mit JA bestätigen: ' ready
[[ $ready == JA ]] || { echo "Abgebrochen. Der Spielserver wurde nicht verändert."; exit 0; }
bash "$stage/install-lobby-update.sh" "$stage/server.x86_64"
install -D -m 0755 "$stage/update_server.sh" "$root/bin/update_server.sh"
install -m 0644 "$stage/legends-returns-update.service" "$stage/legends-returns-update.timer" /etc/systemd/system/
install -d -m 0750 /etc/legends-returns
printf 'LR_GITHUB_TOKEN=%s\n' "$lr_token" > "$stage/update.env"
install -m 0600 "$stage/update.env" /etc/legends-returns/update.env
unset lr_token
systemctl daemon-reload
systemctl enable --now "$unit"
systemctl is-active --quiet "$unit"
echo "LR_AUTOUPDATE_ENABLED"
