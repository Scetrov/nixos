{
  config,
  lib,
  pkgs,
  ...
}:

let
  cfg = config.scetrov.services.sui-maintenance;
  trial = cfg.shadowTrial;
  name = "sui-maintenance-shadow";
  metricsDirectory = "/var/lib/sui-maintenance-shadow-metrics";
  shadowPodman = pkgs.writeShellScriptBin "podman" (
    builtins.readFile ./sui-maintenance-shadow-podman.sh
  );
  inWindow = pkgs.writeShellScript "sui-shadow-in-window" ''
    export TZ=Europe/London
    test "$(${pkgs.coreutils}/bin/date +%F)" = ${lib.escapeShellArg trial.date} || exit 1
    # Do not start a 55-minute attempt after 05:00. Ordinary discovery continues.
    case "$(${pkgs.coreutils}/bin/date +%H)" in
      00|01|02|03|04) exit 0 ;;
      *) exit 1 ;;
    esac
  '';
in
{
  options.scetrov.services.sui-maintenance.shadowTrial = {
    enable = lib.mkEnableOption "the bounded testnet shadow runner";
    arm = lib.mkEnableOption "scheduled candidate builds after the unarmed smoke test";
    date = lib.mkOption {
      type = lib.types.strMatching "[0-9]{4}-[0-9]{2}-[0-9]{2}";
      default = "1970-01-01";
      description = "Approved trial date in Europe/London.";
    };
    commit = lib.mkOption {
      type = lib.types.strMatching "[0-9a-f]{40}";
      default = "0000000000000000000000000000000000000000";
      description = "Independently approved testnet candidate committed in the supplied bundle.";
    };
    bundleSha256 = lib.mkOption { type = lib.types.strMatching "[0-9a-f]{64}"; };
    recipeSha256 = lib.mkOption { type = lib.types.strMatching "[0-9a-f]{64}"; };
    image = lib.mkOption {
      type = lib.types.strMatching "[a-z0-9./_-]+@sha256:[0-9a-f]{64}";
      description = "Approved public, digest-pinned validation image.";
    };
    subIdStart = lib.mkOption {
      type = lib.types.ints.positive;
      description = "Start of a reserved non-overlapping subordinate UID/GID range.";
    };
  };

  config = lib.mkIf trial.enable {
    assertions = [
      {
        assertion = cfg.enable && cfg.enableMonitoring;
        message = "The Sui shadow trial requires monitored discovery.";
      }
      {
        assertion =
          trial.date != "1970-01-01" && trial.commit != "0000000000000000000000000000000000000000";
        message = "The Sui shadow trial needs an explicit date and an approved candidate.";
      }
    ];
    users.groups.${name} = { };
    users.users.${name} = {
      isSystemUser = true;
      group = name;
      home = "/var/lib/${name}/home";
      subUidRanges = [
        {
          startUid = trial.subIdStart;
          count = 65536;
        }
      ];
      subGidRanges = [
        {
          startGid = trial.subIdStart;
          count = 65536;
        }
      ];
    };
    systemd.tmpfiles.rules = [ "d ${metricsDirectory} 2750 ${name} alloy -" ];
    # Reuse successful ticks of the existing timer without sharing its ledger.
    systemd.services.sui-maintenance.unitConfig.OnSuccess = lib.mkIf trial.arm "${name}.service";
    systemd.services.${name} = {
      description = "Bounded, read-only Sui testnet shadow trial";
      wantedBy = lib.optional (!trial.arm) "multi-user.target";
      wants = [ "network-online.target" ];
      after = [ "network-online.target" ];
      path = with pkgs; [
        bash
        coreutils
        git
        nodejs
        util-linux
        gnutar
        gnused
        slirp4netns
        passt
        fuse-overlayfs
      ];
      environment = {
        HOME = "/var/lib/${name}/home";
        XDG_RUNTIME_DIR = "/run/${name}";
        GIT_SSL_CAINFO = "${pkgs.cacert}/etc/ssl/certs/ca-bundle.crt";
        SUI_SHADOW_PODMAN = lib.getExe pkgs.podman;
      };
      serviceConfig = {
        Type = "oneshot";
        User = name;
        Group = name;
        StateDirectory = name;
        StateDirectoryMode = "0700";
        RuntimeDirectory = name;
        RuntimeDirectoryMode = "0700";
        ExecCondition = lib.mkIf trial.arm inWindow;
        ProtectHome = true;
        ProtectSystem = "strict";
        ReadWritePaths = [ metricsDirectory ];
        PrivateTmp = true;
        # Subordinate-ID mapping uses the NixOS newuidmap/newgidmap wrappers.
        # The candidate container itself gets --security-opt=no-new-privileges.
        NoNewPrivileges = false;
        MemoryMax = "6G";
        CPUWeight = 25;
        TasksMax = 256;
        TimeoutStartSec = "55min";
        KillMode = "control-group";
        UMask = "0077";
      };
      script = ''
        set -euo pipefail
        export PATH="${shadowPodman}/bin:/run/wrappers/bin:$PATH"
        umask 077
        # Refuse to use the runner if the service cgroup limit cannot be verified.
        cgroup=$(cut -d: -f3 /proc/self/cgroup)
        test "$(cat "/sys/fs/cgroup$cgroup/memory.max")" = 6442450944
        install -d -m 0700 "$HOME"
        "$SUI_SHADOW_PODMAN" image exists '${trial.image}' || "$SUI_SHADOW_PODMAN" pull '${trial.image}'
        ${lib.optionalString (!trial.arm) ''
          test "$(id -u)" -ne 0
          podman run --rm --userns=keep-id:uid=1000,gid=1000 \
            --cap-drop=ALL --security-opt=no-new-privileges --network=none '${trial.image}' \
            sh -ec 'test "$(id -u)" = 1000; test "$(cat /sys/fs/cgroup/memory.max)" = 6442450944'
          printf 'Shadow smoke passed: rootless Podman with enforced MemoryMax=6G\n'
          exit 0
        ''}
        inputs=/etc/nixos/sui-shadow-inputs
        printf '%s  %s\n' '${trial.bundleSha256}' "$inputs/candidate.bundle" | sha256sum -c --status
        printf '%s  %s\n' '${trial.recipeSha256}' "$inputs/reviewed-recipes.json" | sha256sum -c --status
        scratch=$(mktemp -d "$RUNTIME_DIRECTORY/repo.XXXXXX")
        trap 'rm -rf -- "$scratch"' EXIT
        git clone --quiet --no-checkout "$inputs/candidate.bundle" "$scratch"
        git -C "$scratch" checkout --quiet --detach '${trial.commit}'
        node --input-type=module -e '
          import fs from "node:fs";
          import assert from "node:assert/strict";
          const [recipe, commit, image] = process.argv.slice(1);
          const config = JSON.parse(fs.readFileSync(recipe));
          assert.deepEqual(Object.keys(config.baseCommits), ["testnet"]);
          assert.equal(config.recipes.length, 1);
          assert.equal(config.recipes[0].candidate, commit);
          assert.equal(config.recipes[0].expected.lane, "testnet");
          assert.equal(config.recipes[0].expected.image, image);
        ' "$inputs/reviewed-recipes.json" '${trial.commit}' '${trial.image}'
        install -m 0400 "$inputs/reviewed-recipes.json" "$STATE_DIRECTORY/reviewed-recipes.json"
        bash "$scratch/scripts/maintenance/fetch-testnet-fixtures.sh" "$STATE_DIRECTORY/fixtures/testnet"
        set +e
        bash "$scratch/scripts/maintenance/run-canary.sh" "$STATE_DIRECTORY" '${trial.commit}'
        result=$?
        set -e
        for stat in memory.peak memory.swap.peak memory.events cpu.stat; do
          printf '%s:\n' "$stat"
          if [[ -r "/sys/fs/cgroup$cgroup/$stat" ]]; then
            cat "/sys/fs/cgroup$cgroup/$stat"
          fi
        done
        exit "$result"
      '';
      postStart = lib.optionalString trial.arm ''
        set -euo pipefail
        # A distinct metric prefix keeps trial data out of the production queries.
        tmp=$(mktemp '${metricsDirectory}/.sui-shadow.XXXXXX')
        trap 'rm -f -- "$tmp"' EXIT
        sed -E 's/^(# (HELP|TYPE) )?sui_canary_/\1sui_shadow_canary_/' \
          "$STATE_DIRECTORY/sui-canary.prom" > "$tmp"
        chmod 0640 "$tmp"
        mv -fT "$tmp" '${metricsDirectory}/sui-shadow.prom'
      '';
    };
  };
}
