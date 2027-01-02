{
  # Primary SSH keys (ECDSA P-384) — consumed by modules/core/ssh.nix, modules/profiles/workstation/ssh.nix, and hosts/installer
  users = {
    "framework16" =
      "ecdsa-sha2-nistp384 AAAAE2VjZHNhLXNoYTItbmlzdHAzODQAAAAIbmlzdHAzODQAAABhBEY1RkTyBGJEdBBkTDpOAuZ/TX22qrCPdhLGxep6ma2DHsgorWj3Ejeiv75N89OcDoFAJC7vpWJmoLKkg8zOvate9EP9lkcQRBinyW8X1gEIr20+nmc3+cAQHklyOFzNkA==";
    "mini-pc-k8" =
      "ecdsa-sha2-nistp384 AAAAE2VjZHNhLXNoYTItbmlzdHAzODQAAAAIbmlzdHAzODQAAABhBCdERTnySktDcbXu5wPvnpb9XOQxyS3YLW+NEz8799jYksjO9SqL5ZgOijna/I4Z5PCNk90nr8q4I/tbckk+4wvzqjzTyWDkVG4TQ3YbmkF3LW+ubVmarpoaI/mkzpPZww==";
  };

  systems = {
    ai = "ecdsa-sha2-nistp384 AAAAE2VjZHNhLXNoYTItbmlzdHAzODQAAAAIbmlzdHAzODQAAABhBMpxSZZ+9jrJ/6UK60xNugsTy5eNCeu0RiCodZejaaWJ0sl8O7atHZ88+pP/COpSKMAIA6XYvpKx3ItzUg/Ekv0pXc4QXDqkvX4XvppXalu8T+iJ7vvxzp6o14iw760Fgw==";
    "dns-1" =
      "ecdsa-sha2-nistp384 AAAAE2VjZHNhLXNoYTItbmlzdHAzODQAAAAIbmlzdHAzODQAAABhBEjPlEkvICQdtV5Qp34AksW7/anE8jZFCMl10jipLh2F732v3CSLBfO/NYxQ634B2dTSb1a+G7LbzXxcICjkpAwa4k6VDQYrveNbqKLg7D8yX6CQ42oBWj7hUjukR8uREg==";
    "dns-2" =
      "ecdsa-sha2-nistp384 AAAAE2VjZHNhLXNoYTItbmlzdHAzODQAAAAIbmlzdHAzODQAAABhBBu9rK8GO3I0zszqN9LbTMTlEiQP95+EQ9b5RgYuNaHcgboDE9fmpmAf/wnkiLUs0kyIHb6mza+Iks0mOcqEnn/1PKJokTLOi2b6/xCN6TgUCrA1yh2GGShQvtO8CtFjtg==";
    "framework16" =
      "ecdsa-sha2-nistp384 AAAAE2VjZHNhLXNoYTItbmlzdHAzODQAAAAIbmlzdHAzODQAAABhBCFHPlyF2l4btFO3u3FWYP/QEjKxPopO27ts3Q+OwM/SXy4JA8imR7A2KM1sHqI1weRyC/L2ZfFonFDWVs4DZ0BBgETtJ0p1IBcfdcePT7zKh1AxT6G9HXWaQmoTFmlTqg==";
    "ha-apps-1" =
      "ecdsa-sha2-nistp384 AAAAE2VjZHNhLXNoYTItbmlzdHAzODQAAAAIbmlzdHAzODQAAABhBNoEoA48EkiFtnJV9kScAREBsrIAC3IIUjmCvgdaSGE0kOG5Up5prlNUWkIDAU3PlOmg4w94+qUJwUdV28bwo2FRwtdyKNTy2RAITtVsq8WF/Mk6chjyF3uSxGL7rKgbEw==";
    "ha-apps-2" =
      "ecdsa-sha2-nistp384 AAAAE2VjZHNhLXNoYTItbmlzdHAzODQAAAAIbmlzdHAzODQAAABhBHfiFiBQJdpcR41LXWF1lSsiKn/8jvdg6LFXGB8bRaXSFLA8WjKVwZ9EkLHJ7SDpb6Bn/IggOR0iTG/c7FNTtAenIj9MuMFPpiC3RcAg3QgT9zXG0HHOJuhyHh9Qoxemgw==";
    hermes = "ecdsa-sha2-nistp384 AAAAE2VjZHNhLXNoYTItbmlzdHAzODQAAAAIbmlzdHAzODQAAABhBC4DUOOXf+UuvJ5i7rrqr7g1+sq5NRlF2EnJVrH7jmIokFXcu7vlR2VitTg06OLjk16Ohix0rg0lsIDXWEyun19dJz6EiM20n/QjI+u8HpDoV6VIq3RpQrDmiNASFdgKJA==";
    "mini-pc-k8" =
      "ecdsa-sha2-nistp384 AAAAE2VjZHNhLXNoYTItbmlzdHAzODQAAAAIbmlzdHAzODQAAABhBLUS3dammO22jLUJSanj7qAWVBLt/ofPYvkuZVBURu5sICp6GluVOUjZO3De7LLdQV0R5Aoilu0gkA4MF4mTzAkL3u9nOeMPOc9cQdRcnzhiNmVDJTV0ZUqnNI9zBdEs3w==";
    "proxy-1" =
      "ecdsa-sha2-nistp384 AAAAE2VjZHNhLXNoYTItbmlzdHAzODQAAAAIbmlzdHAzODQAAABhBLJ3NMTl8leP1HahPFwuRbhEOQmyDUzAsqLrvLofgQ7+9At5KWTa1JGz/uIqZ+VaWhzXgEm8rgmLrYGtnEhJn7W3gi8w/X9MIZJ5kaOsQgSKJ7nucDIG1d5Po//ss7GL5w==";
    "proxy-2" =
      "ecdsa-sha2-nistp384 AAAAE2VjZHNhLXNoYTItbmlzdHAzODQAAAAIbmlzdHAzODQAAABhBJflL/Nl+oeUgoIDfdZGyhgtTWA/Nfr6HLXPFQKDZ4C4LVjr0mie83Bbx62M06nCyPeAb+UWoGBlnU/Hlsfj1WWSp/9uXtSg/7hNEZ5yFWbtN80Qfiu0N8eBxqWAj7Ob6g==";
    runner = "ecdsa-sha2-nistp384 AAAAE2VjZHNhLXNoYTItbmlzdHAzODQAAAAIbmlzdHAzODQAAABhBO314Qn7DHRu8BTRpGv8efUBDAJhHXztH5dCx4rDT92qMBkgBk/Jdf9xriflqhAhDfUArBwGUJHLshqbqwb4rSjmiYxmYsPl5bsJJre6TG0ZmA50EVDnU60kHVnICUYl+w==";
    "ssh-jump" =
      "ecdsa-sha2-nistp384 AAAAE2VjZHNhLXNoYTItbmlzdHAzODQAAAAIbmlzdHAzODQAAABhBCZwQDh5N8mAA+xYltX5XoyH6FnLcuR2yG07X5S36SjNISJaBidhCqZirXouIpkwYKLaF1aBl8V0PEEpDiS/p/DfbLdtHVMejanx79483FFQM0eomIx3osY/HufyjpLcgQ==";
    "ssh-jump-1" =
      "ecdsa-sha2-nistp384 AAAAE2VjZHNhLXNoYTItbmlzdHAzODQAAAAIbmlzdHAzODQAAABhBCZwQDh5N8mAA+xYltX5XoyH6FnLcuR2yG07X5S36SjNISJaBidhCqZirXouIpkwYKLaF1aBl8V0PEEpDiS/p/DfbLdtHVMejanx79483FFQM0eomIx3osY/HufyjpLcgQ==";
    "ssh-jump-2" =
      "ecdsa-sha2-nistp384 AAAAE2VjZHNhLXNoYTItbmlzdHAzODQAAAAIbmlzdHAzODQAAABhBCZwQDh5N8mAA+xYltX5XoyH6FnLcuR2yG07X5S36SjNISJaBidhCqZirXouIpkwYKLaF1aBl8V0PEEpDiS/p/DfbLdtHVMejanx79483FFQM0eomIx3osY/HufyjpLcgQ==";
    unifi = "ecdsa-sha2-nistp384 AAAAE2VjZHNhLXNoYTItbmlzdHAzODQAAAAIbmlzdHAzODQAAABhBP9041Rolix9SO42LZ0w8YHPNhe2G1MiNg2oHY8kdgKSlqkfP+RKARmp0Tb2S+Sw7rSnjKbyGa+8vFQcBf2GwAYxaVlSgnxhsZu9K35tvmrqTiROtZkpyTyNyHFhXRMx+g==";
  };

  # Legacy Ed25519 keys — consumed by secrets/secrets.nix (agenix until ryantm/agenix#468)
  # and temporarily retained as SSH fallback in modules/core/ssh.nix, modules/profiles/workstation/ssh.nix, and hosts/installer
  agenix = {
    users = {
      framework16 = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIEf6WmbVLtsFDAKNuJL0ur9qbA888lkoa9Al+BH4JJUN";
      "mini-pc-k8" = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIIEuwrn3ECrhaFbKMwFAoJnyvP8xSnWy42c8DhGvM7X3";
    };

    systems = {
      framework16 = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIAHdeMjubgGQ2IfzMOIcEM8KzgqzQBmOf8gfK6rMVjG4";
      "mini-pc-k8" = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIB7U4lpnYLZPcBG3NlZCeQZCcDuG+yOlU0mcRwG/7RG0";
    };

    servers = {
      "ha-apps-1" = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIIsXz5qrMjJJDPfXNzw8apdZXKlc14EQqMzbxYMsL4Id";
      "ha-apps-2" = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIJqHVz5a3yPqOvPni0zQZQQSmYEI7F0pHjCtXj1GR8vM";
      hermes = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIEm8jN/N2MfTYL7kzO42n+TgPahaFHGR2LBdaUWwiRmj";
      "proxy-1" = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIHaSG4IJeX11ttubQfFYkvO8mXdjozpNe/UsZjHfJH+c";
      "proxy-2" = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIC6W0IK2LHiku9P02t7sjz1J4E/WGeTLbPMlQ074nGfF";
      runner = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIPY7L6AMx4Kun2Wbde65gLH82MFcUnsxsNYpJz+4pAwj";
      "ssh-jump-1" = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIK/pTPmYgzYBwAX3vfv6Z7TkBq/pdhLocOEGpfpBsbG9";
      "ssh-jump-2" = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAILsxIXil5lyYVEh0hKGjh3tsCpgMVmS3NFLghrQ2pbrR";
    };
  };

  externalHosts = {
    "pve-n150" =
      "ecdsa-sha2-nistp384 AAAAE2VjZHNhLXNoYTItbmlzdHAzODQAAAAIbmlzdHAzODQAAABhBLYyH1EsLmWJemFRHYN3yO9mxFq+Z+uK6mwzvD2ZKA7/1I9A7xOYr2PwNxALt4jZ6SbDru00R4C50sn2K7BClhuJOdO469hzF6Z27j25NA+2Kncre19QH2USvNtab006XA==";
    # TrueNAS 27.0.0 middleware provisions default ssh-keygen -A keys (Ed25519/RSA/ECDSA P-256)
    # with no WebUI ECDSA P-384 host-key rotation; revisit once TrueNAS adds native support (#64).
    truenas = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAILrZ1s6+K990tCf/R3OhBjRr66qKbxuRXZ1Z9A4tH6HJ";
    "pve-aix1pro" =
      "ecdsa-sha2-nistp384 AAAAE2VjZHNhLXNoYTItbmlzdHAzODQAAAAIbmlzdHAzODQAAABhBAIzlENVIyxcx1SYUtg8NlIEKISYjElG0KYxXKXgsPBs9ccUmQAEHpvuTHlRqHohJj4DKvMhkdtKjdY7o/G9YuJgGKve4vOvlY35Y7eu5LBjweVJPyY1QeWZuDmyRnUMBw==";
    pbs = "ecdsa-sha2-nistp384 AAAAE2VjZHNhLXNoYTItbmlzdHAzODQAAAAIbmlzdHAzODQAAABhBFq71MuTZv7jEjak+Qcsp/1pQH1inplPyFbQAFwNM3iRiSmthzLVhW4Ky58T8o0g08N47QlB1PvhqYxV0B/RMOVUeKgKuuEjGpNMAi4tEUE7EllhIwxC/Wt9hEo65nx2jg==";
  };

  ci = {
    runnerDeployKey = "ecdsa-sha2-nistp384 AAAAE2VjZHNhLXNoYTItbmlzdHAzODQAAAAIbmlzdHAzODQAAABhBDahJhEDjoihfw4tc4p2L3DLNICCfk4OwhssVTj7+wcZ4CWjUfIAI7vHAsKNC9uWOLjcH3dk0YIdI9VYdPtxP259QC3p42ULZUsjZb9fdcsN16wvImZXbWTxqt/15gJy3A==";
  };
}
