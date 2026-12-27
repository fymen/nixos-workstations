{ lib, ... }:
{
  imports = [ ../../modules/symphony ];
  # The native tracker can dispatch real work. Enable only after a separate rollout.
  services.symphony.enable = lib.mkDefault false;
}
