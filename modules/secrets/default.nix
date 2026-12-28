{ lib, username, ... }:

{
  age.secrets = {
    atuin-credentials = {
      file = ../../secrets/atuin-credentials.age;
      owner = username;
      group = "users";
      mode = "0400";
    };
    attic-netrc = {
      file = ../../secrets/attic-netrc.age;
      owner = "root";
      group = "users";
      mode = "0440";
    };
  }
  // lib.optionalAttrs (builtins.pathExists ../../secrets/attic-push-token.age) {
    attic-push-token = {
      file = ../../secrets/attic-push-token.age;
      owner = "root";
      group = "root";
      mode = "0400";
    };
  };
}
