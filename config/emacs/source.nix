# Preserve the evaluated Org source for both tangling and Home Manager.
let
  inherit (import ../../migration/artifacts.nix) local;
  template = builtins.readFile ./emacs.org + "\n"; # retain the original final empty line
  marker = "@LOCAL_ROUTER_KEY@";
  content = builtins.replaceStrings [ marker ] [ local.routerKey ] template;
in
assert builtins.length (builtins.split marker template) == 3;
assert builtins.match "[a-zA-Z0-9_-]+" local.routerKey != null;
builtins.path { name = "emacs.org"; path = builtins.toFile "emacs.org" content; }
