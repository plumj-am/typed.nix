# Hardened multi-user server PAM limits example.
{
  limits = [
    {
      domain = "*";
      type = "hard";
      item = "core";
      value = 0;
    }
    {
      domain = "*";
      type = "soft";
      item = "nproc";
      value = 4096;
    }
    {
      domain = "*";
      type = "hard";
      item = "nproc";
      value = 8192;
    }
    {
      domain = "@users";
      type = "-";
      item = "maxlogins";
      value = 4;
    }
    {
      domain = "%users";
      type = "-";
      item = "maxlogins";
      value = 32;
    }
    {
      domain = "1000:60000";
      type = "-";
      item = "nonewprivs";
      value = 1;
    }
  ];
}
