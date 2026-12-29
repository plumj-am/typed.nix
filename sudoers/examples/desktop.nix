# Desktop sudoers configuration (interactive feedback, no lecture, preserved env).
{
  defaults = {
    pwfeedback = true;
    lecture = false;
    env_keep = {
      add = [
        "DISPLAY"
        "EDITOR"
        "PATH"
      ];
    };
    timestamp_timeout = 15;
  };

  rules = [
    {
      comment = "Members of wheel may run any command.";
      users = [ "%wheel" ];
      hosts = "ALL";
      runAs = "ALL:ALL";
      commands = [ "ALL" ];
    }
  ];
}
