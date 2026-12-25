{
  inputs,
  pkgs,
  config,
  username,
  ...
}: let
  inherit (import ../../../migration/artifacts.nix) userFiles;
in {
  environment.systemPackages = [
    pkgs.age
    inputs.agenix.packages."x86_64-linux".default
  ];

  age.identityPaths = ["/etc/ssh/id_ed25519"];

  age.secrets.hermes-weixin-env = {
    file = "${inputs.mysecrets}${userFiles.messaging}";
    mode = "0600";
    owner = username;
    group = "users";
  };
  age.secrets.deepseek-api-key = {
    file = "${inputs.mysecrets}${userFiles.provider}";
    mode = "0600";
    owner = username;
    group = "users";
  };

  age.secrets.${userFiles.first.name} = {
    symlink = false;
    file = "${inputs.mysecrets}${userFiles.first.file}";

    path = userFiles.first.path;
    mode = "600";
    owner = username;
    group = "users";
  };

  age.secrets.${userFiles.second.name} = {
    file = "${inputs.mysecrets}${userFiles.second.file}";
    mode = "600";
    path = userFiles.second.path;
    owner = username;
  };

  age.secrets."bw" = {
    file = "${inputs.mysecrets}${userFiles.vault.file}";
    path = userFiles.vault.path;
    mode = "600";
    owner = username;
    group = "users";
  };
}
