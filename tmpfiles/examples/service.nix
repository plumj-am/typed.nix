# Service tmpfiles.d configuration using specifiers, base64 content,
# credentials, ACLs, xattrs, and age-by prefixes.
[
  {
    type = "d";
    path = "%t/myservice";
    mode = "0750";
    user = "root";
    group = "root";
  }
  {
    type = "f~";
    path = "%t/myservice/banner";
    mode = "0644";
    user = "root";
    group = "root";
    argument = "SGVsbG8gd29ybGQK";
  }
  {
    type = "f^";
    path = "%t/myservice/token";
    mode = "0600";
    user = "root";
    group = "root";
    argument = "api-token";
  }
  {
    type = "e";
    path = "/var/tmp/myservice";
    mode = "0755";
    user = "root";
    group = "root";
    age = "~mM:7d";
  }
  {
    type = "a+";
    path = "/var/log/myservice";
    argument = "d:g:adm:r-x,g:adm:r-x";
  }
  {
    type = "t";
    path = "/var/log/myservice";
    argument = "user.service=myservice";
  }
  {
    type = "x";
    path = "/var/tmp/myservice/keep-*";
  }
]
