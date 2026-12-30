# Minimal flat-options tmux configuration example (auto-dispatched by scope).
{
  options = {
    escape-time = 0;
    default-terminal = "tmux-256color";
    mouse = true;
    history-limit = 10000;
    mode-keys = "vi";
    cursor-style = "block";
  };

  bindings = [
    {
      key = "r";
      command = "source-file ~/.tmux.conf";
    }
  ];
}
