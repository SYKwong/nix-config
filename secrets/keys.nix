{
  # Primary SSH keys (ECDSA P-384) — consumed by modules/core/ssh.nix and hosts/installer
  users = {
    "framework16" =
      "ecdsa-sha2-nistp384 AAAAE2VjZHNhLXNoYTItbmlzdHAzODQAAAAIbmlzdHAzODQAAABhBEY1RkTyBGJEdBBkTDpOAuZ/TX22qrCPdhLGxep6ma2DHsgorWj3Ejeiv75N89OcDoFAJC7vpWJmoLKkg8zOvate9EP9lkcQRBinyW8X1gEIr20+nmc3+cAQHklyOFzNkA==";
    "mini-pc-k8" =
      "ecdsa-sha2-nistp384 AAAAE2VjZHNhLXNoYTItbmlzdHAzODQAAAAIbmlzdHAzODQAAABhBCdERTnySktDcbXu5wPvnpb9XOQxyS3YLW+NEz8799jYksjO9SqL5ZgOijna/I4Z5PCNk90nr8q4I/tbckk+4wvzqjzTyWDkVG4TQ3YbmkF3LW+ubVmarpoaI/mkzpPZww==";
  };

  systems = {
    "framework16" =
      "ecdsa-sha2-nistp384 AAAAE2VjZHNhLXNoYTItbmlzdHAzODQAAAAIbmlzdHAzODQAAABhBCFHPlyF2l4btFO3u3FWYP/QEjKxPopO27ts3Q+OwM/SXy4JA8imR7A2KM1sHqI1weRyC/L2ZfFonFDWVs4DZ0BBgETtJ0p1IBcfdcePT7zKh1AxT6G9HXWaQmoTFmlTqg==";
    "mini-pc-k8" =
      "ecdsa-sha2-nistp384 AAAAE2VjZHNhLXNoYTItbmlzdHAzODQAAAAIbmlzdHAzODQAAABhBLUS3dammO22jLUJSanj7qAWVBLt/ofPYvkuZVBURu5sICp6GluVOUjZO3De7LLdQV0R5Aoilu0gkA4MF4mTzAkL3u9nOeMPOc9cQdRcnzhiNmVDJTV0ZUqnNI9zBdEs3w==";
  };

  # Legacy Ed25519 keys — consumed by secrets/secrets.nix (agenix until ryantm/agenix#468)
  # and temporarily retained as SSH fallback in modules/core/ssh.nix and hosts/installer
  agenix = {
    users = {
      framework16 = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIEf6WmbVLtsFDAKNuJL0ur9qbA888lkoa9Al+BH4JJUN";
      "mini-pc-k8" = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIIEuwrn3ECrhaFbKMwFAoJnyvP8xSnWy42c8DhGvM7X3";
    };

    systems = {
      framework16 = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIAHdeMjubgGQ2IfzMOIcEM8KzgqzQBmOf8gfK6rMVjG4";
      "mini-pc-k8" = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIB7U4lpnYLZPcBG3NlZCeQZCcDuG+yOlU0mcRwG/7RG0";
    };
  };

  externalHosts = {
    "ssh-jump" =
      "ecdsa-sha2-nistp384 AAAAE2VjZHNhLXNoYTItbmlzdHAzODQAAAAIbmlzdHAzODQAAABhBMgqtU5B7tjaO9/0U7s3zOyZyEqsvKuW0tGYKjcJ804/QkXfLwnni1nSDbkgg/tD97/D/KRbgngsUh/qCCDVIMMcSigAnuaFW9n7vcsG8f9dc5Ck67+IlqWdiX3560noRA==";
  };
}
