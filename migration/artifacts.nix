# Pinned public material only. Never follow the production branch at evaluation time.
let
  source = (builtins.fetchTree {
    type = "github";
    owner = "fymen";
    repo = "play-with-nixOS";
    rev = "63880d9c1d3d1feaca1e78394267d253bb081654";
    narHash = "sha256-k9ZxGDiw9yfz9lUyD4NdbUf27WoJQBsqTvUNxsunxRo=";
  }).outPath;
  file = name: builtins.path { path = source + "/" + name; };
  # Read data only from the exact source above. Field positions belong to
  # this revision. Review every extraction if the snapshot is ever replaced.
  fields = name: let
    lines = builtins.filter builtins.isString (builtins.split "\n" (builtins.readFile (source + "/" + name)));
    line = n: builtins.elemAt lines (n - 1);
    capture = n: pattern: let
      match = builtins.match pattern (line n);
    in assert match != null && builtins.length match == 1; builtins.head match;
  in {
    inherit capture;
    string = n: capture n ''[^"]*"([^"]+)"[^"]*'';
  };
  desktop = fields "hosts/desktop/configuration.nix";
  home = fields "hosts/desktop/home.nix";
  desktopSsh = fields "config/desktop-home.nix";
  client = fields "hosts/desktop/yamabiko.nix";
  model = n: desktop.capture n ''[ ]*[^=]+ = (/[^[:cntrl:]]+)'';
  privateFiles = fields "hosts/desktop/secrets/default.nix";
  misc = fields "config/misc.nix";
  editor = fields "config/emacs/default.nix";
  # Keep variable expansion in our own module. Read only the literal suffix.
  suffix = src: n: src.capture n ''[^"]*"[$][{][^}]+[}]([^"]+)"[^"]*'';
in {
  inherit file;
  # Resolve only the original non-flake input, never a moving branch.
  # The public snapshot above authenticates the lock record as well.
  privateInput = let
    lock = builtins.fromJSON (builtins.readFile (source + "/flake.lock"));
    node = lock.nodes.${lock.nodes.${lock.root}.inputs.mysecrets};
  in assert node.flake == false && node.locked.type == "git";
    builtins.fetchTree { inherit (node.locked) type url ref rev narHash; };
  # Home Manager assigns these store names to path literals. Preserve the
  # original identities when reading the files from a fixed store tree.
  wallpapers = builtins.path { name = "hm_wallpapers"; path = source + "/config/wallpapers"; };
  wallpaper = name: file ("config/wallpapers/" + name);
  icons = builtins.path { name = "hm_wlogout"; path = source + "/config/wlogout"; };
  feeds = builtins.path { name = "hm_elfeed.org"; path = source + "/config/emacs/elfeed.org"; };
  laptopKey = (fields "hosts/laptop/configuration.nix").string 90;
  network = {
    oracle = desktopSsh.string 125;
    racknerd = desktopSsh.string 129;
    relay = desktopSsh.string 135;
    cloud = home.string 452;
    vps = home.string 456;
    racknerdClient = client.string 49;
    oracleClient = client.string 55;
  };
  local = {
    dataDevice = desktop.string 56;
    mainModel = model 144;
    mainProjection = model 145;
    localModel = model 150;
    localProjection = model 151;
    routerKey = desktop.string 163;
  };
  userFiles = {
    first = { name = privateFiles.string 27; path = privateFiles.string 31; file = suffix privateFiles 29; };
    second = { name = privateFiles.string 37; path = privateFiles.string 40; file = suffix privateFiles 38; };
    vault = { path = privateFiles.string 46; file = suffix privateFiles 45; };
    messaging = suffix privateFiles 15;
    provider = suffix privateFiles 21;
  };
  personal = {
    roam = { directory = misc.string 8; repo = suffix misc 41; };
    blog = { directory = misc.string 9; repo = suffix misc 53; };
    secrets = { directory = misc.string 10; repo = suffix misc 45; };
    passwordStore = suffix misc 49;
    emacs = suffix editor 38;
  };
  git = source + "/config/git.nix";
  hardware = host: source + "/hosts/" + host + "/hardware-configuration.nix";
  relay = file "hosts/racknerd-vps/cloudflare.json";
  clientKey = host: file ("hosts/" + host + "/secrets/tsubasa.age");
  brokers = source + "/scripts";
  laptopAlias = builtins.elemAt (builtins.fromJSON (builtins.readFile (source + "/inventory/hosts.json"))).laptop.aliases 1;
  peer = let
    home = builtins.readFile (source + "/hosts/desktop/home.nix");
    parts = builtins.split ''vps104Peer = "([0-9.]+)";'' home;
  in assert builtins.length parts == 3; builtins.head (builtins.elemAt parts 1);
}
