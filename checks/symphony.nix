{ configurations, lib }:
let
  inherit (configurations) desktop laptop;
  on = desktop.extendModules { modules = [ { services.symphony.enable = true; } ]; };
  rollback = on.extendModules { modules = [ { services.symphony.allowWorkpad = false; } ]; };
  bundle = host: host.pkgs.linkFarm "workstation-symphony-units" (lib.genAttrs [
    "symphony.service" "ws-symphony-tracker.service"
    "ws-symphony-draft.socket" "ws-symphony-draft@.service"
  ] (name: "${host.config.systemd.units.${name}.unit}/${name}"));
  cfg = on.config;
  unit = cfg.systemd.services.symphony;
  reader = cfg.systemd.services.ws-symphony-tracker;
  publisher = cfg.systemd.services."ws-symphony-draft@";
  socket = cfg.systemd.sockets.ws-symphony-draft;
  old = [ "agent-maintainer" "agent-developer" "agent-reviewer" ];
  isolated = host: let c = host.config; in
    lib.all (n: !(builtins.hasAttr n c.systemd.services)
        && !(builtins.hasAttr n c.systemd.sockets) && !(builtins.hasAttr n c.users.users)) old;
  absent = host: !(host.config.systemd.services ? symphony)
    && !(host.config.systemd.services ? "ws-symphony-draft@")
    && !(host.config.systemd.services ? ws-symphony-tracker)
    && !(host.config.systemd.sockets ? ws-symphony-draft)
    && !(host.config.users.groups ? ws-symphony-draft) && isolated host;
  independent = name: let
    row = cfg.systemd.services.${name};
  in lib.all (dep: !(lib.elem dep
       (row.requires ++ row.wants ++ row.after ++ row.bindsTo ++ row.partOf ++ row.requisite))) [ "symphony.service" "ws-symphony-tracker.service" "ws-symphony-draft.socket" "ws-symphony-draft@.service" ];
  nonAgentUnits = host: builtins.removeAttrs host.config.systemd.services [ "symphony" "ws-symphony-tracker" "ws-symphony-draft@" ];
  sameUnits = builtins.attrNames (nonAgentUnits on) == builtins.attrNames (nonAgentUnits desktop)
    && lib.all (name:
      cfg.systemd.units."${name}.service".text == desktop.config.systemd.units."${name}.service".text
    ) (builtins.filter (name: cfg.systemd.services.${name}.enable
       && builtins.hasAttr "${name}.service" cfg.systemd.units) (builtins.attrNames (nonAgentUnits desktop)));
  # Reinsert the unmodified original importer only for the migration comparison.
  restored = desktop.extendModules { modules = [ ../system/agent-identities.nix ]; };
  checks = {
    originalDesktop = builtins.hashString "sha256" restored.config.system.build.toplevel.drvPath
      == (builtins.fromJSON (builtins.readFile ../migration/baseline.json)).hosts.desktop.drvSha256;
    noOldAgents = isolated on && absent desktop && absent laptop;
    laptopNoImport = !(laptop.options.services ? symphony);
    optional = cfg.services.symphony.enable && !desktop.config.services.symphony.enable
      && lib.hasInfix "/bin/symphony " unit.serviceConfig.ExecStart
      && lib.hasSuffix " /run/ws-symphony-tracker/WORKFLOW.md" unit.serviceConfig.ExecStart
      && unit.unitConfig.ConditionPathExists == "/var/lib/ws-symphony-authorized-after"
      && lib.all (u: u.unitConfig.ConditionPathExists == unit.unitConfig.ConditionPathExists)
        [ reader socket publisher ];
    noSecrets = !(unit.environment ? GITHUB_TOKEN) && !(unit.environment ? GH_TOKEN)
      && !(unit.serviceConfig ? EnvironmentFile) && !(unit.serviceConfig ? LoadCredentialEncrypted)
      && unit.environment.SYMPHONY_SINCE == publisher.environment.SYMPHONY_SINCE
      && lib.length unit.serviceConfig.BindReadOnlyPaths == 3
      && lib.any (lib.hasSuffix ":${unit.environment.HOME}/.agents/skills") unit.serviceConfig.BindReadOnlyPaths
      && lib.hasSuffix "-WORKFLOW.md" reader.environment.SYMPHONY_TEMPLATE;
    releaseDirectory = unit.serviceConfig.RuntimeDirectory == "ws-symphony-runtime"
      && unit.serviceConfig.RuntimeDirectoryMode == "0700"
      && unit.environment.SYMPHONY_INSTALL_DIR == "/run/${unit.serviceConfig.RuntimeDirectory}"
      && unit.serviceConfig.StateDirectory == "ws-symphony-native"
      && unit.serviceConfig.StateDirectoryMode == "0700";
    trackerIsolation = reader.serviceConfig.DynamicUser && reader.serviceConfig.Type == "notify"
      && reader.serviceConfig.User != publisher.serviceConfig.User && reader.serviceConfig.User != unit.serviceConfig.User
      && reader.serviceConfig.LoadCredentialEncrypted == "symphony-maintainer:/etc/credstore.encrypted/symphony-maintainer.cred"
      && reader.serviceConfig.Group == socket.socketConfig.SocketGroup
      && reader.serviceConfig.RuntimeDirectoryMode == "0750"
      && lib.elem "ws-symphony-tracker.service" unit.wants;
    rollbackDraftsOnly = let
      services = rollback.config.systemd.services;
      writer = services."ws-symphony-draft@";
    in unit.environment.SYMPHONY_WORKPAD == "1" && publisher.environment.SYMPHONY_WORKPAD == "1"
      && lib.all (s: s.environment.SYMPHONY_WORKPAD == "0"
        && s.environment.SYMPHONY_POLICY == unit.environment.SYMPHONY_POLICY
        && s.environment.SYMPHONY_DRAFT_FILES == unit.environment.SYMPHONY_DRAFT_FILES)
        [ services.symphony writer ]
      && !(writer.serviceConfig ? StateDirectory)
      && writer.serviceConfig.LoadCredentialEncrypted == publisher.serviceConfig.LoadCredentialEncrypted
      && services.symphony.serviceConfig.StateDirectory == unit.serviceConfig.StateDirectory;
    draftIsolation = publisher.serviceConfig.DynamicUser
      && publisher.serviceConfig.User != unit.serviceConfig.User
      && publisher.serviceConfig.StateDirectory == "ws-symphony-workpads"
      && publisher.serviceConfig.StateDirectoryMode == "0700"
      && publisher.serviceConfig.StandardInput == "socket"
      && publisher.serviceConfig.StandardOutput == "socket"
      && publisher.serviceConfig.LoadCredentialEncrypted == "symphony-workstation-developer:/etc/credstore.encrypted/symphony-workstation-developer.cred"
      && !(unit.serviceConfig ? LoadCredentialEncrypted)
      && !(publisher.serviceConfig ? EnvironmentFile)
      && socket.socketConfig.Accept && socket.socketConfig.SocketMode == "0660"
      && socket.socketConfig.SocketGroup == "ws-symphony-draft"
      && unit.serviceConfig.SupplementaryGroups == [ socket.socketConfig.SocketGroup ]
      && lib.elem "ws-symphony-draft.socket" unit.requires
      && unit.environment.SYMPHONY_DRAFT_FILES == publisher.environment.SYMPHONY_DRAFT_FILES
      && unit.environment.SYMPHONY_DRAFT_FILES == "null";
    sandbox = unit.serviceConfig.DynamicUser && unit.serviceConfig.NoNewPrivileges
      && unit.serviceConfig.ProtectHome && unit.serviceConfig.PrivateDevices
      && unit.serviceConfig.ProtectSystem == "strict" && unit.serviceConfig.CapabilityBoundingSet == "";
    oneWay = unit.wantedBy == [ "multi-user.target" ] && unit.requiredBy == []
      && lib.all independent (builtins.attrNames (nonAgentUnits desktop));
    otherServicesUnchanged = sameUnits;
    laptopBootOnly = lib.all (r: r.branches.main.operation == "boot") laptop.config.services.comin.remotes;
  };
in {
  inherit on;
  units = bundle on;
  rollbackUnits = bundle rollback;
  verified = builtins.mapAttrs (name: ok: assert lib.assertMsg ok ("Workstation assertion failed: " + name); ok) checks;
}
