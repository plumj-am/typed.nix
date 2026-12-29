# Production Forgejo app.ini configuration behind a TLS reverse proxy.
{
  settings = {
    default = {
      APP_NAME = "Example Git Forge";
      RUN_MODE = "prod";
    };

    server = {
      DOMAIN = "git.example.com";
      ROOT_URL = "https://git.example.com/";
      LANDING_PAGE = "/explore";
      HTTP_ADDR = "::1";
      HTTP_PORT = 8001;
      SSH_DOMAIN = "git.example.com";
      SSH_PORT = 22;
      START_SSH_SERVER = false;
      OFFLINE_MODE = false;
    };

    database = {
      DB_TYPE = "postgres";
      HOST = "/run/postgresql";
      NAME = "forgejo";
      USER = "forgejo";
      SSL_MODE = "disable";
    };

    security = {
      INSTALL_LOCK = true;
      PASSWORD_HASH_ALGO = "argon2";
    };

    service = {
      DISABLE_REGISTRATION = true;
      DEFAULT_USER_VISIBILITY = "private";
    };

    session = {
      COOKIE_SECURE = true;
      SAME_SITE = "strict";
    };

    cache = {
      ADAPTER = "memory";
      ITEM_TTL = "16h";
    };

    repository = {
      DEFAULT_BRANCH = "main";
      DISABLE_STARS = true;
    };

    "repository.pull-request" = {
      DEFAULT_MERGE_STYLE = "merge";
      DEFAULT_UPDATE_STYLE = "merge";
    };

    "repository.signing" = {
      FORMAT = "openpgp";
      SIGNING_KEY = "default";
      MERGES = "always";
    };

    "repository.upload" = {
      FILE_MAX_SIZE = 100;
      MAX_FILES = 10;
    };

    "cron.archive_cleanup" = {
      SCHEDULE = "@every 4h";
      OLDER_THAN = "4h";
    };

    packages = {
      ENABLED = true;
      LIMIT_TOTAL_OWNER_SIZE = "4 GiB";
    };

    actions = {
      ENABLED = true;
      LOG_COMPRESSION = "zstd";
      ZOMBIE_TASK_TIMEOUT = "10m";
    };

    "log.console" = {
      LEVEL = "Info";
      STDERR = true;
    };

    "storage.attachments" = {
      STORAGE_TYPE = "local";
      PATH = "/var/lib/forgejo/data/attachments";
    };

    "git.config" = {
      "diff.algorithm" = "histogram";
      "core.logAllRefUpdates" = true;
    };

    webhook = {
      ALLOWED_HOST_LIST = [
        "127.0.0.1"
        "::1"
        "localhost"
      ];
    };

    other = {
      SHOW_FOOTER_VERSION = false;
      SHOW_FOOTER_TEMPLATE_LOAD_TIME = false;
    };
  };
}
