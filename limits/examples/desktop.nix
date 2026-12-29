# Desktop / audio workstation PAM limits example.
{
  limits = [
    {
      domain = "*";
      type = "soft";
      item = "nofile";
      value = 65536;
    }
    {
      domain = "*";
      type = "hard";
      item = "nofile";
      value = 524288;
    }
    {
      domain = "@audio";
      type = "-";
      item = "rtprio";
      value = 95;
    }
    {
      domain = "@audio";
      type = "-";
      item = "memlock";
      value = "unlimited";
    }
    {
      domain = "@audio";
      type = "-";
      item = "nice";
      value = -19;
    }
  ];
}
