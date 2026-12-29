# Hardened server sudoers configuration with aliases, scoped Defaults, and I/O logging.
{
  aliases = {
    users = {
      ADMINS = [ "%wheel" ];
      DEPLOYERS = [ "deploy" ];
    };
    hosts = {
      SERVERS = [
        "web1"
        "web2"
      ];
    };
    runas = {
      ROOT_ONLY = [ "root" ];
    };
    commands = {
      SERVICE_OPS = [
        "/run/current-system/sw/bin/systemctl restart *"
        "/run/current-system/sw/bin/systemctl reload *"
        "/run/current-system/sw/bin/journalctl -u *"
      ];
    };
  };

  defaults = {
    env_reset = true;
    use_pty = true;
    pwfeedback = true;
    lecture = false;
    timestamp_timeout = 0;
    passwd_tries = 3;
    umask = "0027";
    syslog = "authpriv";
    syslog_goodpri = "notice";
    syslog_badpri = "alert";
    log_input = true;
    log_output = true;
    env_keep = {
      add = [
        "DISPLAY"
        "EDITOR"
        "PATH"
      ];
    };
    "@SERVERS" = {
      log_host = true;
      log_year = true;
    };
    ":DEPLOYERS" = {
      requiretty = false;
    };
    "!SERVICE_OPS" = {
      noexec = true;
    };
    ">ROOT_ONLY" = {
      always_set_home = true;
    };
  };

  rules = [
    {
      comment = "Administrators may run any command with password authentication.";
      users = [ "ADMINS" ];
      hosts = "ALL";
      runAs = {
        users = [ "ROOT_ONLY" ];
        groups = [ "ALL" ];
      };
      tags = [
        "PASSWD"
        "LOG_INPUT"
        "LOG_OUTPUT"
      ];
      commands = [ "ALL" ];
    }
    {
      comment = "Deployment automation may restart services without a password.";
      users = [ "DEPLOYERS" ];
      hosts = [ "SERVERS" ];
      runAs = "ROOT_ONLY";
      tags = [
        "NOPASSWD"
        "NOEXEC"
      ];
      commands = [ "SERVICE_OPS" ];
    }
  ];
}
