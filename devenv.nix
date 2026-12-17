{ pkgs, ... }: {
  # cachix management needs trusted-user in nix.conf; off so devenv evaluates without it.
  cachix.enable = false;

  # Both spike runtimes live in one shell until ADR-0003 picks one; then the loser is removed.
  languages.elixir.enable = true;
  languages.javascript.enable = true;
  languages.javascript.bun.enable = true;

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
