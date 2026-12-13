{ username, ... }:

{
  age.secrets = {
    atuin-credentials = {
      file = ../../secrets/atuin-credentials.age;
      owner = username;
      group = "users";
      mode = "0400";
    };
  };
}
