# Example NixOS module using `typed.sudoers`.
{ ... }:
{
  typed.sudoers = {
    defaults = {
      pwfeedback = true;
      lecture = false;
      timestamp_timeout = 0;
      env_keep = {
        add = [
          "DISPLAY"
          "EDITOR"
          "PATH"
        ];
      };
    };

    aliases.commands.SYSTEMCTL = [
      "/run/current-system/sw/bin/systemctl status *"
      "/run/current-system/sw/bin/systemctl restart *"
    ];

    rules = [
      {
        users = [ "%wheel" ];
        hosts = "ALL";
        runAs = "ALL:ALL";
        commands = [ "ALL" ];
      }
      {
        users = [ "ops" ];
        hosts = "ALL";
        runAs = "root";
        tags = [ "NOPASSWD" ];
        commands = [ "SYSTEMCTL" ];
      }
    ];
  };
}
