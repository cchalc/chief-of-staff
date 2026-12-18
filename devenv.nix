{ pkgs, ... }: {
  # cachix management needs trusted-user in nix.conf; off so devenv evaluates without it.
  cachix.enable = false;

  # The runtime is Elixir/OTP (ADR-0003). Bun was removed with the Effect spike.
  languages.elixir.enable = true;

  packages = [
    pkgs.just
    pkgs.bats
    pkgs.sqlite
    pkgs.jq
    pkgs.shellcheck
    pkgs.check-jsonschema
  ];

  enterShell = ''
    # Runtime state (the SQLite event log) lives outside the repo, so nothing personal is tracked.
    export COS_HOME="''${COS_HOME:-$HOME/.local/state/chief-of-staff}"
  '';
}
