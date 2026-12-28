# Example: Complex ordered storage & control-flow udev rules demonstrating
# IMPORT{builtin}, GOTO/LABEL, !=, +=, -=, :=, OPTIONS, and RUN{builtin}.
[
  {
    comment = "Skip non-block devices and remove events.";
    notMatch = {
      SUBSYSTEM = "block";
    };
    set = {
      GOTO = "storage_end";
    };
  }
  {
    match = {
      ACTION = "remove";
    };
    set = {
      GOTO = "storage_end";
    };
  }
  {
    comment = "Probe filesystem metadata and tag NVMe partitions.";
    clauses = [
      {
        key = "KERNEL";
        op = "==";
        value = "nvme*p*";
      }
      {
        key = "IMPORT";
        attr = "builtin";
        op = "=";
        value = "blkid";
      }
      {
        key = "ENV";
        attr = "ID_FS_TYPE";
        op = "==";
        value = "ext4";
      }
      {
        key = "SYMLINK";
        op = "+=";
        value = "disk/by-custom/%E{ID_FS_UUID}";
      }
      {
        key = "OPTIONS";
        op = "+=";
        value = "link_priority=-100";
      }
      {
        key = "OPTIONS";
        op = "+=";
        value = "watch";
      }
    ];
    final = {
      MODE = "0660";
    };
  }
  {
    set = {
      LABEL = "storage_end";
    };
  }
]
