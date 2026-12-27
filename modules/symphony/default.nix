{ config, lib, pkgs, ... }:
let
  cfg = config.services.symphony;
  symphony = pkgs.callPackage ./package.nix { };
  home = "/var/lib/ws-symphony-native";
  tracker = "ws-symphony-tracker";
  runtime = "ws-symphony-runtime";
  workflow = "/run/${tracker}/WORKFLOW.md";
  since = "/var/lib/ws-symphony-authorized-after";
  policy = pkgs.writeText "workstation-policy.sha256" (lib.concatMapStrings (file:
    "${builtins.hashFile "sha256" (../../. + "/${file}")}  ${file}\n") [
      "WORKFLOW.md" "AGENTS.md" "Makefile"
      ".agents/skills/workstation-change/SKILL.md"
    ]);
  requirements = pkgs.writeTextDir "requirements.toml" (builtins.readFile ./requirements.toml);
  login = pkgs.writeText "codex-config.toml" ''
    forced_login_method = "chatgpt"
    cli_auth_credentials_store = "file"
    web_search = "disabled"
    [analytics]
    enabled = false
    [feedback]
    enabled = false
  '';
  checkLogin = pkgs.writeShellScript "check-workstation-login" ''
    set -eo pipefail
    # The sandbox rules must name the same files that Codex resolves.
    test "$HOME" = "$STATE_DIRECTORY"
    test "$(${pkgs.coreutils}/bin/realpath -e "$STATE_DIRECTORY")" = /var/lib/private/ws-symphony-native
    test -r ${workflow}
    ${pkgs.codex}/bin/codex login status 2>&1 | ${pkgs.gnugrep}/bin/grep -qi "Logged in using ChatGPT"
  '';
  socket = "ws-symphony-draft";
  tools = with pkgs; [ bash bubblewrap coreutils curl git gnugrep gnumake jq nix python3 gitleaks ];
  submit = pkgs.writeShellScriptBin "workstation-submit" ''
    exec ${pkgs.python3}/bin/python3 -IB ${./.}/submit.py "$@"
  '';
  # Check the clean reconstruction without the App credential, login or network.
  verify = pkgs.writeShellScript "verify-workstation-draft" ''
    mounts=()
    while read -r path; do mounts+=(--ro-bind "$path" "$path"); done < ${pkgs.closureInfo { rootPaths = tools; }}/store-paths
    exec bwrap --unshare-all --new-session --die-with-parent --clearenv \
      "''${mounts[@]}" --ro-bind "$PWD" /checkout --chdir /checkout \
      --proc /proc --dev /dev --tmpfs /tmp --symlink ${pkgs.bash}/bin/sh /bin/sh \
      --symlink ${pkgs.coreutils}/bin/env /usr/bin/env --setenv PATH "${lib.makeBinPath tools}" \
      --setenv HOME /tmp --setenv LANG C.UTF-8 --setenv NIX_REMOTE dummy:// -- make ci
  '';
  isolation = {
    DynamicUser = true;
    UMask = "0077";
    NoNewPrivileges = true;
    PrivateTmp = true;
    PrivateDevices = true;
    ProtectHome = true;
    ProtectSystem = "strict";
    ProtectProc = "invisible";
    CapabilityBoundingSet = "";
    LimitCORE = 0;
    UnsetEnvironment = [ "GITHUB_TOKEN" "GH_TOKEN" "OPENAI_API_KEY" "CODEX_API_KEY" ];
  };
in
{
  options.services.symphony.enable = lib.mkEnableOption "OpenAI Symphony for workstation Issues";

  options.services.symphony.allowWorkpad = lib.mkOption {
    type = lib.types.bool;
    default = true;
    description = "Accept research Issues and allow the Developer to request an Issues write grant.";
  };

  options.services.symphony.draftFiles = lib.mkOption {
    type = lib.types.nullOr (lib.types.listOf lib.types.str);
    default = null;
    description = "Optional narrower file list. The installed path policy always applies.";
  };

  config = lib.mkIf cfg.enable {
    users.groups.${socket} = { };
    systemd.services.${tracker} = {
      description = "Refresh read-only workstation Tracker credentials";
      partOf = [ "symphony.service" ];
      after = [ "network.target" ];
      unitConfig.ConditionPathExists = since;
      path = [ pkgs.curl pkgs.openssl.bin ];
      environment = {
        SYMPHONY_TEMPLATE = "${../../WORKFLOW.md}";
        SSL_CERT_FILE = "/etc/ssl/certs/ca-certificates.crt";
      };
      serviceConfig = isolation // {
        Type = "notify";
        User = "ws-sym-read";
        Group = socket;
        RuntimeDirectory = tracker;
        RuntimeDirectoryMode = "0750";
        LoadCredentialEncrypted = "symphony-maintainer:/etc/credstore.encrypted/symphony-maintainer.cred";
        InaccessiblePaths = [ "-/run/secrets" "-/run/user" "-/etc/credstore.encrypted" "-${home}" "-/run/ws-symphony-draft.sock" ];
        ExecStart = "${pkgs.python3}/bin/python3 -IB ${./.}/tracker.py";
        Restart = "on-failure";
        RestartSec = 60;
        TimeoutStartSec = 150;
      };
    };
    systemd.sockets.${socket} = {
      unitConfig.ConditionPathExists = since;
      partOf = [ "symphony.service" ];
      socketConfig = {
        ListenStream = "/run/ws-symphony-draft.sock";
        SocketGroup = socket;
        SocketMode = "0660";
        Accept = true;
        MaxConnections = 1;
        RemoveOnStop = true;
      };
    };
    systemd.services."${socket}@" = {
      description = "Deliver an authorized workstation Workpad or draft";
      unitConfig.ConditionPathExists = since;
      path = tools ++ [ pkgs.openssl.bin ];
      environment = {
        SYMPHONY_HOOK = "${./.}/task.sh";
        SYMPHONY_SINCE = since;
        SYMPHONY_POLICY = "${policy}";
        SYMPHONY_VERIFY = "${verify}";
        SYMPHONY_DRAFT_FILES = builtins.toJSON cfg.draftFiles;
        SYMPHONY_WORKPAD = if cfg.allowWorkpad then "1" else "0";
        GIT_TERMINAL_PROMPT = "0";
        GIT_CONFIG_NOSYSTEM = "1";
        SSL_CERT_FILE = "/etc/ssl/certs/ca-certificates.crt";
        HOME = "/tmp";
      };
      serviceConfig = isolation // lib.optionalAttrs cfg.allowWorkpad {
        StateDirectory = "ws-symphony-workpads";
        StateDirectoryMode = "0700";
      } // {
        ExecStart = "${pkgs.python3}/bin/python3 -IB ${./.}/publish.py";
        User = "ws-sym-publish";
        StandardInput = "socket";
        StandardOutput = "socket";
        StandardError = "journal";
        LoadCredentialEncrypted = "symphony-workstation-developer:/etc/credstore.encrypted/symphony-workstation-developer.cred";
        InaccessiblePaths = [ "-/run/secrets" "-/run/user" "-/etc/credstore.encrypted" "-${home}" "-/run/${tracker}" ];
        RuntimeMaxSec = 510;
      };
    };
    systemd.services.symphony = {
      description = "OpenAI Symphony for nixos-workstations";
      wantedBy = [ "multi-user.target" ];
      requires = [ "${socket}.socket" ];
      wants = [ "${tracker}.service" ];
      after = [ "network.target" "${socket}.socket" "${tracker}.service" ];
      unitConfig.ConditionPathExists = since;
      path = tools ++ [ pkgs.codex submit ];
      environment = {
        HOME = home;
        # Burrito executes its extracted release. Persistent state may be mounted noexec.
        SYMPHONY_INSTALL_DIR = "/run/${runtime}";
        SYMPHONY_WORKFLOW = workflow;
        SYMPHONY_SINCE = since;
        SYMPHONY_POLICY = "${policy}";
        GIT_CONFIG_NOSYSTEM = "1";
        ERL_CRASH_DUMP = "/dev/null";
        SSL_CERT_FILE = "/etc/ssl/certs/ca-certificates.crt";
        SYMPHONY_WORKSPACES = "${home}/work";
        SYMPHONY_DRAFT_FILES = builtins.toJSON cfg.draftFiles;
        SYMPHONY_WORKPAD = if cfg.allowWorkpad then "1" else "0";
        SYMPHONY_HOOK = "${./.}/task.sh";
        GIT_TERMINAL_PROMPT = "0";
        # Symphony starts hooks and Codex in login shells. Keep this unit's PATH.
        __ETC_PROFILE_SOURCED = "1";
      };
      serviceConfig = isolation // {
        SupplementaryGroups = [ socket ];
        Type = "simple";
        ExecStartPre = "${checkLogin}";
        ExecStart = "${lib.getExe symphony} --i-understand-that-this-will-be-running-without-the-usual-guardrails --logs-root ${home}/logs ${workflow}";
        BindReadOnlyPaths = [
          "${requirements}:/etc/codex"
          "${login}:${home}/.codex/config.toml"
          "${../../.agents/skills}:${home}/.agents/skills"
        ];
        StandardOutput = "null";
        StandardError = "null";
        User = "ws-symphony";
        RuntimeDirectory = runtime;
        RuntimeDirectoryMode = "0700";
        StateDirectory = "ws-symphony-native";
        StateDirectoryMode = "0700";
        WorkingDirectory = home;
        Restart = "on-failure";
        RestartSec = 60;
        InaccessiblePaths = [ "-/run/secrets" "-/run/credentials" "-/run/user" "-/etc/credstore.encrypted" ];
      };
    };
  };
}
