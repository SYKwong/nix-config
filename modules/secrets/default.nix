{ username, ... }:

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
  };
}
