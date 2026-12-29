# Minimal Forgejo app.ini configuration example.
{
  settings = {
    DEFAULT = {
      APP_NAME = "My Git Forge";
      RUN_MODE = "prod";
    };

    server = {
      DOMAIN = "git.example.com";
      ROOT_URL = "https://git.example.com/";
      HTTP_ADDR = "127.0.0.1";
      HTTP_PORT = 3000;
    };

    database = {
      DB_TYPE = "sqlite3";
      PATH = "/var/lib/forgejo/data/forgejo.db";
    };

    security = {
      INSTALL_LOCK = true;
    };
  };
}
