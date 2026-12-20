#!/usr/bin/env bash
set -euo pipefail
export PATH=/run/current-system/sw/bin
failed() {
  echo REHEARSAL_FAILED
  systemctl --failed --no-pager || true
  ip -brief address || true
  journalctl -b -n 25 --no-pager -u network-addresses-eth0 -u NetworkManager || true
  journalctl -b -n 10 --no-pager -u blocky || true
  systemctl poweroff --no-block
}
trap failed EXIT
profile=/nix/var/nix/profiles/system
current=/run/current-system
for arg in $(cat /proc/cmdline); do
  case $arg in
    rehearsal=*) phase=${arg#*=} ;;
    peer=*) peer=${arg#*=} ;;
  esac
done

healthy() {
  local unit
  for unit in NetworkManager sshd blocky syncthing prometheus prometheus-blackbox-exporter alertmanager alloy; do
    systemctl is-active --quiet "$unit" || return 1
  done
  ip -4 addr show eth0 | grep -q 'inet 10.229.10.1/16 ' || return 1
  ip -4 addr show eth0 | grep -q 'inet 10.229.53.1/16 ' || return 1
  ssh-keyscan -T 5 -t ed25519 10.229.10.1 2>/dev/null | grep -q ssh-ed25519 || return 1
  [[ $(dig +short +tries=1 +time=3 @10.229.53.1 metrics.net.scetrov.live A) == 10.229.10.2 ]] || return 1
  [[ $(dig +short +tries=1 +time=3 @10.229.53.1 t.m-kosche.com A) == 10.229.53.1 ]] || return 1
  # The isolated guest generates its own self-signed Syncthing identity.
  curl -kfsS --max-time 5 https://127.0.0.1:8384/rest/noauth/health | grep -q '"OK"' || return 1
  curl -fsS --max-time 5 http://127.0.0.1:9090/-/ready >/dev/null || return 1
  curl -fsS --max-time 5 http://127.0.0.1:9093/-/ready >/dev/null || return 1
  curl -fsS --max-time 5 http://127.0.0.1:9115/metrics >/dev/null || return 1
}

check() {
  [[ $(uname -m) == aarch64 && $(readlink -f "$current") == "$(readlink -f "$profile")" ]]
  [[ $(nixos-version) == "$1".* ]]
  for _ in {1..60}; do
    if healthy; then
      [[ -z $(systemctl --failed --no-legend --plain) ]]
      echo "Healthy: $(nixos-version) $(readlink "$profile")"
      return 0
    fi
    sleep 5
  done
  return 1
}

case $phase in
  baseline)
    nix-env --profile "$profile" --set "$(readlink -f "$current")"
    check 26.05 ;;
  upgrade|repeat)
    check 26.05
    nix-env --profile "$profile" --set "$peer"
    "$profile/bin/switch-to-configuration" switch
    check 26.11 ;;
  target|final) check 26.11 ;;
  rollback)
    check 26.11
    nix-env --profile "$profile" --rollback
    [[ $(readlink -f "$profile") == "$peer" ]]
    "$profile/bin/switch-to-configuration" switch
    check 26.05 ;;
  restored) check 26.05 ;;
  *) exit 2 ;;
esac
trap - EXIT
echo "REHEARSAL_PASS:$phase"
systemctl poweroff --no-block
