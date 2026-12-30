# Modern terminal-friendly tmux configuration example.
{
  server = {
    default-terminal = "tmux-256color";
    escape-time = 10;
    focus-events = true;
    extended-keys = "on";
    terminal-features = [
      ",xterm-256color:RGB"
      ",alacritty:RGB"
    ];
    terminal-overrides = [
      ",xterm-256color:Tc"
    ];
  };

  session = {
    prefix = "C-a";
    mouse = true;
    base-index = 1;
    history-limit = 50000;
    renumber-windows = true;
    status-position = "top";
    status-bg = "#1e1e2e";
    status-fg = "colour250";
    update-environment = [
      "DISPLAY"
      "WAYLAND_DISPLAY"
      "SSH_AUTH_SOCK"
    ];
  };

  window = {
    mode-keys = "vi";
    pane-base-index = 1;
    aggressive-resize = true;
    clock-mode-colour = "cyan";
  };

  pane = {
    cursor-style = "bar";
    allow-passthrough = "on";
  };

  bindings = [
    {
      unbind = true;
      key = "C-b";
    }
    {
      key = "C-a";
      command = "send-prefix";
    }
    {
      key = "|";
      command = "split-window -h -c \"#{pane_current_path}\"";
      note = "Split pane horizontally";
    }
    {
      key = "-";
      command = "split-window -v -c \"#{pane_current_path}\"";
      note = "Split pane vertically";
    }
    {
      key = "H";
      repeat = true;
      command = "resize-pane -L 5";
    }
    {
      key = "J";
      repeat = true;
      command = "resize-pane -D 5";
    }
    {
      key = "K";
      repeat = true;
      command = "resize-pane -U 5";
    }
    {
      key = "L";
      repeat = true;
      command = "resize-pane -R 5";
    }
    {
      table = "root";
      key = "M-Left";
      command = "select-pane -L";
    }
    {
      table = "root";
      key = "M-Right";
      command = "select-pane -R";
    }
    {
      table = "copy-mode-vi";
      key = "v";
      command = "send-keys -X begin-selection";
    }
  ];
}
