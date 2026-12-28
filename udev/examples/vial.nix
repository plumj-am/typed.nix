# Example: Vial & Corne v4 USB HID keyboard udev rules.
[
  {
    comment = "Universal Vial rule.";
    match = {
      KERNEL = "hidraw*";
      SUBSYSTEM = "hidraw";
      ATTRS.serial = "*vial:f64c2b3c*";
    };
    set = {
      MODE = "0660";
      GROUP = "users";
    };
    add = {
      TAG = [ "uaccess" ];
    };
  }
  {
    comment = "Specific rule for Corne v4.";
    match = {
      KERNEL = "hidraw*";
      SUBSYSTEM = "hidraw";
      ATTRS = {
        idVendor = "4653";
        idProduct = "0004";
      };
    };
    set = {
      MODE = "0660";
      GROUP = "users";
    };
    add = {
      TAG = [ "uaccess" ];
    };
  }
]
