#!/usr/bin/env nu
# Generate and verify the Linux udev rule schema for typed-udev.nix.
#
# Usage:
#   nu schema/generate.nu                  # write schema/udev.json
#   nu schema/generate.nu --verify-live    # also verify every key/op/attr/builtin/option
#                                          # against live `udevadm verify`

const KEYS = {
  ACTION: {
    operators: ["==" "!="]
    attr: "forbidden"
    valueParser: "action"
    role: "match"
    description: "Match the name of the event action."
  }
  DEVPATH: {
    operators: ["==" "!="]
    attr: "forbidden"
    valueParser: "string"
    role: "match"
    description: "Match the devpath of the event device."
  }
  KERNEL: {
    operators: ["==" "!="]
    attr: "forbidden"
    valueParser: "string"
    role: "match"
    description: "Match the name of the event device."
  }
  KERNELS: {
    operators: ["==" "!="]
    attr: "forbidden"
    valueParser: "string"
    role: "match"
    description: "Search the devpath upwards for a matching device name."
  }
  NAME: {
    operators: ["==" "!=" "=" ":="]
    attr: "forbidden"
    valueParser: "non_empty"
    role: "both"
    description: "Match or set the name of a network interface."
  }
  SYMLINK: {
    operators: ["==" "!=" "=" "+=" "-=" ":="]
    attr: "forbidden"
    valueParser: "non_empty"
    role: "both"
    description: "Match or manage symlinks to the device node."
  }
  SUBSYSTEM: {
    operators: ["==" "!="]
    attr: "forbidden"
    valueParser: "string"
    role: "match"
    description: "Match the subsystem of the event device."
  }
  SUBSYSTEMS: {
    operators: ["==" "!="]
    attr: "forbidden"
    valueParser: "string"
    role: "match"
    description: "Search the devpath upwards for a matching device subsystem."
  }
  DRIVER: {
    operators: ["==" "!="]
    attr: "forbidden"
    valueParser: "string"
    role: "match"
    description: "Match the driver name of the event device."
  }
  DRIVERS: {
    operators: ["==" "!="]
    attr: "forbidden"
    valueParser: "string"
    role: "match"
    description: "Search the devpath upwards for a matching device driver."
  }
  ATTR: {
    operators: ["==" "!=" "="]
    attr: "required"
    attrParser: "attr_name"
    valueParser: "string"
    role: "both"
    description: "Match or write a sysfs attribute value of the event device."
  }
  ATTRS: {
    operators: ["==" "!="]
    attr: "required"
    attrParser: "attr_name"
    valueParser: "string"
    role: "match"
    description: "Search the devpath upwards for a matching sysfs attribute value."
  }
  SYSCTL: {
    operators: ["==" "!=" "="]
    attr: "required"
    attrParser: "sysctl_name"
    valueParser: "string"
    role: "both"
    description: "Match or set a kernel sysctl parameter."
  }
  ENV: {
    operators: ["==" "!=" "=" "+="]
    attr: "required"
    attrParser: "env_name"
    valueParser: "string"
    role: "both"
    description: "Match or set a device property value."
  }
  CONST: {
    operators: ["==" "!="]
    attr: "required"
    attrParser: "const_type"
    valueParser: "string"
    role: "match"
    description: "Match a system-wide constant (arch or virt)."
  }
  TAG: {
    operators: ["==" "!=" "=" "+=" "-="]
    attr: "forbidden"
    valueParser: "tag"
    role: "both"
    description: "Match or manage tags attached to the event device."
  }
  TAGS: {
    operators: ["==" "!="]
    attr: "forbidden"
    valueParser: "tag"
    role: "match"
    description: "Search the devpath upwards for a device with a matching tag."
  }
  PROGRAM: {
    operators: ["==" "!=" "=" "+=" ":="]
    attr: "forbidden"
    valueParser: "non_empty"
    role: "match"
    description: "Execute a program to determine device name or match result."
  }
  RESULT: {
    operators: ["==" "!="]
    attr: "forbidden"
    valueParser: "string"
    role: "match"
    description: "Match the output string of the last PROGRAM call."
  }
  IMPORT: {
    operators: ["==" "!=" "=" "+=" ":="]
    attr: "required"
    attrParser: "import_type"
    valueParser: "import_value"
    role: "both"
    description: "Import device properties from a program, builtin, file, db, cmdline, or parent."
  }
  TEST: {
    operators: ["==" "!="]
    attr: "optional"
    attrParser: "test_mode"
    valueParser: "non_empty"
    role: "match"
    description: "Test the existence of a file, optionally checking its octal mode."
  }
  OWNER: {
    operators: ["=" ":="]
    attr: "forbidden"
    valueParser: "non_empty"
    role: "assign"
    description: "Set the owner of the device node."
  }
  GROUP: {
    operators: ["=" ":="]
    attr: "forbidden"
    valueParser: "non_empty"
    role: "assign"
    description: "Set the group of the device node."
  }
  MODE: {
    operators: ["=" ":="]
    attr: "forbidden"
    valueParser: "octal_mode"
    role: "assign"
    description: "Set the octal permission mode of the device node."
  }
  SECLABEL: {
    operators: ["=" "+="]
    attr: "required"
    attrParser: "seclabel_name"
    valueParser: "non_empty"
    role: "assign"
    description: "Apply a Linux Security Module label to the device node."
  }
  RUN: {
    operators: ["=" "+=" ":="]
    attr: "optional"
    attrParser: "run_type"
    valueParser: "run_value"
    role: "assign"
    description: "Add a program or builtin to the list of commands executed after rule processing."
  }
  LABEL: {
    operators: ["="]
    attr: "forbidden"
    valueParser: "non_empty"
    role: "control"
    description: "Named label to which a preceding GOTO may jump."
  }
  GOTO: {
    operators: ["="]
    attr: "forbidden"
    valueParser: "non_empty"
    role: "control"
    description: "Jump forward to the matching LABEL."
  }
  OPTIONS: {
    operators: ["=" "+=" ":="]
    attr: "forbidden"
    valueParser: "options"
    role: "assign"
    description: "Rule and device options (link_priority, string_escape, static_node, watch, nowatch, db_persist, log_level, dump, dump-json)."
  }
}

const REMOVED_KEYS = {
  DEVNAME: "DEVNAME is not a valid udev rule key; match ENV{DEVNAME} or KERNEL instead"
  WAIT_FOR: "WAIT_FOR was removed in modern systemd/udev"
}

const ENUMS = {
  actions: [
    "add"
    "remove"
    "change"
    "move"
    "online"
    "offline"
    "bind"
    "unbind"
  ]
  importTypes: [
    "program"
    "builtin"
    "file"
    "db"
    "cmdline"
    "parent"
  ]
  runTypes: [
    "program"
    "builtin"
  ]
  constTypes: [
    "arch"
    "virt"
  ]
  builtins: [
    "blkid"
    "btrfs"
    "factory_reset"
    "hwdb"
    "input_id"
    "keyboard"
    "kmod"
    "net_driver"
    "net_id"
    "net_setup_link"
    "path_id"
    "uaccess"
    "usb_id"
  ]
  optionFlags: [
    "watch"
    "nowatch"
    "db_persist"
    "dump"
    "dump-json"
  ]
  optionKeys: [
    "link_priority"
    "string_escape"
    "static_node"
    "log_level"
  ]
  removedOptions: {
    last_rule: "OPTIONS=\"last_rule\" was removed in modern systemd/udev; use GOTO/LABEL instead"
    ignore_device: "OPTIONS=\"ignore_device\" was removed in modern systemd/udev"
    ignore_remove: "OPTIONS=\"ignore_remove\" was removed in modern systemd/udev"
    event_timeout: "OPTIONS=\"event_timeout=...\" was removed in modern systemd/udev"
  }
  stringEscapes: [
    "none"
    "replace"
  ]
  logLevels: [
    "0"
    "1"
    "2"
    "3"
    "4"
    "5"
    "6"
    "7"
    "emerg"
    "alert"
    "crit"
    "err"
    "warning"
    "notice"
    "info"
    "debug"
    "reset"
  ]
  deprecatedTags: {
    "udev-acl": "TAG+=\"udev-acl\" is deprecated in modern systemd/udev; use TAG+=\"uaccess\" instead"
  }
}

const SAMPLE_ATTR = {
  ATTR: "idVendor"
  ATTRS: "idVendor"
  SYSCTL: "net.ipv4.ip_forward"
  ENV: "FOO"
  CONST: "arch"
  IMPORT: "builtin"
  TEST: "0644"
  SECLABEL: "selinux"
  RUN: "program"
}

const SAMPLE_VALUE = {
  ACTION: "add"
  MODE: "0660"
  OWNER: "0"
  GROUP: "0"
  IMPORT: "blkid"
  RUN: "/bin/true"
  OPTIONS: "watch"
  CONST: "x86-64"
  TEST: "/etc/passwd"
  GOTO: "end"
  LABEL: "end"
}

def probe-rule [tmp: path, content: string]: nothing -> bool {
  let file = ($tmp | path join "probe.rules")
  ($content + "\n") | save --force $file
  let res = (^udevadm verify --resolve-names=never --no-summary $file | complete)
  $res.exit_code == 0
}

def verify-live []: nothing -> nothing {
  let tmp = (mktemp --directory)
  let ops = ["==" "!=" "=" "+=" "-=" ":="]
  mut failures = []

  try {
    # 1. Verify every active key x operator x with/without attr
    for entry in ($KEYS | transpose key spec) {
      let k = $entry.key
      let spec = $entry.spec
      let attr = ($SAMPLE_ATTR | get --optional $k | default "foo")
      let val = ($SAMPLE_VALUE | get --optional $k | default "foo")

      for op in $ops {
        let prefix = if $k == "LABEL" { "KERNEL==\"sda\", GOTO=\"end\"\n" } else { "" }
        let suffix = if $k == "GOTO" {
          "\nLABEL=\"end\""
        } else if $k == "LABEL" {
          ""
        } else if ($op in ["==" "!="]) {
          ", MODE=\"0660\""
        } else {
          ""
        }

        let expect_no_attr = ($op in $spec.operators) and ($spec.attr != "required")
        let actual_no_attr = (probe-rule $tmp $"($prefix)($k)($op)\"($val)\"($suffix)")
        if $actual_no_attr != $expect_no_attr {
          $failures ++= [$"key ($k) without attr op=($op): expected ($expect_no_attr), udevadm returned ($actual_no_attr)"]
        }

        let expect_with_attr = ($op in $spec.operators) and ($spec.attr != "forbidden")
        let actual_with_attr = (probe-rule $tmp $"($prefix)($k){($attr)}($op)\"($val)\"($suffix)")
        if $actual_with_attr != $expect_with_attr {
          $failures ++= [$"key ($k){($attr)} op=($op): expected ($expect_with_attr), udevadm returned ($actual_with_attr)"]
        }
      }
    }

    # 2. Verify removed keys are rejected
    for entry in ($REMOVED_KEYS | transpose key hint) {
      let ok = (probe-rule $tmp $"($entry.key)==\"foo\", MODE=\"0660\"")
      if $ok {
        $failures ++= [$"removed key ($entry.key) was unexpectedly accepted by udevadm"]
      }
    }

    # 3. Verify all builtins are accepted
    for b in $ENUMS.builtins {
      let ok = (probe-rule $tmp $"KERNEL==\"sda\", IMPORT{builtin}=\"($b)\"")
      if (not $ok) {
        $failures ++= [$"builtin ($b) was rejected by udevadm"]
      }
    }

    # 4. Verify option flags and removed options
    for f in $ENUMS.optionFlags {
      let ok = (probe-rule $tmp $"KERNEL==\"sda\", OPTIONS+=\"($f)\"")
      if (not $ok) {
        $failures ++= [$"option flag ($f) was rejected by udevadm"]
      }
    }
    for entry in ($ENUMS.removedOptions | transpose opt hint) {
      let val = if $entry.opt == "event_timeout" { "event_timeout=30" } else { $entry.opt }
      let ok = (probe-rule $tmp $"KERNEL==\"sda\", OPTIONS+=\"($val)\"")
      if $ok {
        $failures ++= [$"removed option ($val) was unexpectedly accepted by udevadm"]
      }
    }
  } catch {|err|
    rm --recursive --force $tmp
    error make $err
  }

  rm --recursive --force $tmp

  if ($failures | is-not-empty) {
    for f in $failures {
      print --stderr $"VERIFY FAIL: ($f)"
    }
    exit 1
  }
  print $"Live verification passed: ($KEYS | columns | length) keys, ($ENUMS.builtins | length) builtins, ($ENUMS.optionFlags | length) option flags."
}

def main [
  --verify-live  # Verify schema against live `udevadm verify`
  --dry-run      # Preview without overwriting schema/udev.json
]: nothing -> nothing {
  let out_path = ($env.FILE_PWD | path join "udev.json")
  let systemd_ver = (
    let res = (^udevadm --version | complete);
    if $res.exit_code == 0 { $res.stdout | str trim } else { "unknown" }
  )

  let doc = {
    schemaVersion: 1
    verifiedWithSystemd: $systemd_ver
    keys: $KEYS
    removedKeys: $REMOVED_KEYS
    enums: $ENUMS
  }

  if $dry_run {
    print $"[dry-run] Would write ($out_path) \(systemd ($systemd_ver)\)"
  } else {
    ($doc | to json --indent 2) + "\n" | save --force $out_path
    print $"Wrote ($out_path)"
  }

  if $verify_live {
    verify-live
  }
}
