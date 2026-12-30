# Typical server tmpfiles.d configuration: service state directories, runtime
# sockets, cache cleanup ages, symlink management, and btrfs/journal attributes.
[
  {
    comment = "Application state and cache directories.";
    type = "d";
    path = "/var/lib/myapp";
    mode = "0750";
    user = "root";
    group = "root";
  }
  {
    type = "d";
    path = "/var/cache/myapp";
    mode = "0750";
    user = "root";
    group = "root";
    age = "30d";
  }
  {
    type = "D!";
    path = "/run/myapp/scratch";
    mode = "0700";
    user = "root";
    group = "root";
    age = "1d";
  }
  {
    comment = "Atomic symlink to active release.";
    type = "L";
    force = true;
    path = "/var/lib/myapp/current";
    argument = "/var/lib/myapp/releases/v1";
  }
  {
    comment = "Disable copy-on-write on database storage directory.";
    type = "h";
    path = "/var/lib/myapp/db";
    argument = "+C";
  }
  {
    comment = "Ensure SSH host key permissions.";
    type = "z";
    path = "/etc/ssh/ssh_host_ed25519_key";
    mode = "0600";
    user = "root";
    group = "root";
  }
]
