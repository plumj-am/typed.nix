# Cross-setting invariants and security/performance warnings for
# containers.conf, storage.conf, and registries.conf.
{ lib }:
let
  parsers = import ./parsers.nix { inherit lib; };
  inherit (builtins)
    attrNames
    elem
    isAttrs
    isList
    isString
    ;
  inherit (lib)
    concatMap
    hasPrefix
    imap0
    optional
    optionals
    ;

  builtinRuntimes = [
    "crun"
    "runc"
    "kata"
    "runsc"
    "runj"
    "ocijail"
    "youki"
    "krun"
    "crun-vm"
    "crun-wasm"
  ];

  checkContainersWhole =
    containers:
    let
      c = containers.containers or { };
      e = containers.engine or { };
      n = containers.network or { };

      # engine.runtimes_flags must reference a declared or built-in runtime.
      declaredRuntimes = attrNames (e.runtimes or { });
      flagErrors = concatMap (
        rt:
        optional (
          !(elem rt declaredRuntimes || elem rt builtinRuntimes)
        ) "containers.engine.runtimes_flags.${rt}: runtime `${rt}` is not declared in `engine.runtimes`"
      ) (attrNames (e.runtimes_flags or { }));

      # network.default_subnet_pools: pool.size must be >= base CIDR prefix length.
      poolErrors = concatMap (
        item:
        let
          pool = item.pool;
          idx = item.idx;
          base = pool.base or null;
          size = pool.size or null;
          parsed = if isString base then parsers.parseCidr base else null;
        in
        optional (parsed != null && size != null && size < parsed.prefix)
          "containers.network.default_subnet_pools[${toString idx}]: `size` (${toString size}) cannot be smaller than `base` prefix length (/${toString parsed.prefix})"
      ) (imap0 (idx: pool: { inherit idx pool; }) (n.default_subnet_pools or [ ]));

      warnings =
        optional (c.privileged or false
        ) "containers.containers.privileged: running all containers privileged disables container isolation"
        ++
          optional ((c.pids_limit or null) == 0 || (c.pids_limit or null) == -1)
            "containers.containers.pids_limit: unlimited container PIDs allows fork bombs to exhaust host PIDs"
        ++
          optional ((e.init_path or null) != null && (c.init_path or null) != null)
            "containers.engine.init_path: both `engine.init_path` and `containers.init_path` are set; `engine.init_path` is deprecated and has lower priority"
        ++ optional (
          (e.database_backend or null) == "boltdb"
        ) "containers.engine.database_backend: `boltdb` is deprecated; prefer `sqlite`";
    in
    {
      errors = flagErrors ++ poolErrors;
      inherit warnings;
    };

  checkStorageWhole =
    storage:
    let
      driver = storage.driver or null;
      graphroot = storage.graphroot or null;
      imagestore = storage.imagestore or null;
      rootlessPath = storage.rootless_storage_path or null;
      opts = storage.options or { };

      errors = optional (
        imagestore != null && graphroot != null && imagestore == graphroot
      ) "storage.imagestore: must differ from `storage.graphroot` (`${graphroot}`)";

      otherDriverWarns =
        if driver == null then
          [ ]
        else
          let
            effectiveDriver = if driver == "overlay2" then "overlay" else driver;
            driverTables = [
              "overlay"
              "vfs"
              "btrfs"
              "zfs"
            ];
          in
          concatMap (
            dt:
            optional (
              dt != effectiveDriver && (opts.${dt} or { }) != { }
            ) "storage.options.${dt}: configured while `storage.driver` is `${driver}`"
          ) driverTables;

      warnings =
        optional (driver == "vfs")
          "storage.driver: `vfs` copies every layer without copy-on-write and has severe disk and performance overhead"
        ++ optional (
          driver == "overlay2"
        ) "storage.driver: `overlay2` is a deprecated alias; use `overlay` instead"
        ++ optional (
          graphroot != null && rootlessPath != null
        ) "storage.rootless_storage_path: ignored when `storage.graphroot` is also set (deprecated)"
        ++ otherDriverWarns;
    in
    {
      inherit errors warnings;
    };

  checkRegistriesWhole =
    registries:
    let
      regList = registries.registry or [ ];

      perRegistry = imap0 (
        idx: reg:
        let
          ctx = "registries.registry[${toString idx}]";
          prefix = reg.prefix or "";
          location = reg.location or "";
          mirrorByDigest = reg.mirror-by-digest-only or false;
          mirrors = reg.mirror or [ ];

          regErrors =
            optional (prefix == "" && location == "") "${ctx}: must set at least `location` or `prefix`"
            ++ optional (
              prefix != "" && location == "" && !(hasPrefix "*." prefix)
            ) "${ctx}: `location` is required when `prefix` (`${prefix}`) is not a wildcard (`*.example.com`)"
            ++
              concatMap
                (
                  m:
                  let
                    mctx = "${ctx}.mirror[${toString m.idx}]";
                    mloc = m.mirror.location or "";
                    mpfm = m.mirror.pull-from-mirror or "";
                  in
                  optional (mloc == "") "${mctx}: `location` is required on registry mirrors"
                  ++
                    optional (mirrorByDigest && mpfm != "")
                      "${mctx}: `pull-from-mirror` cannot be set when parent registry has `mirror-by-digest-only = true`"
                )
                (
                  imap0 (midx: mirror: {
                    idx = midx;
                    inherit mirror;
                  }) (if isList mirrors then mirrors else [ ])
                );

          regWarnings =
            optional (reg.insecure or false
            ) "${ctx}: `insecure = true` skips TLS verification and allows unencrypted HTTP"
            ++
              concatMap
                (
                  m:
                  optional (m.mirror.insecure or false)
                    "${ctx}.mirror[${toString m.idx}]: `insecure = true` skips TLS verification and allows unencrypted HTTP"
                )
                (
                  imap0 (midx: mirror: {
                    idx = midx;
                    inherit mirror;
                  }) (if isList mirrors then mirrors else [ ])
                );
        in
        {
          errors = regErrors;
          warnings = regWarnings;
        }
      ) (if isList regList then regList else [ ]);

      topWarnings =
        optional ((registries.short-name-mode or null) == "disabled")
          "registries.short-name-mode: `disabled` allows unqualified image names to resolve without confirmation; prefer `enforcing` or `permissive`";
    in
    {
      errors = concatMap (r: r.errors) perRegistry;
      warnings = topWarnings ++ concatMap (r: r.warnings) perRegistry;
    };

  checkWhole =
    {
      containers,
      storage,
      registries,
    }:
    let
      cRes = checkContainersWhole containers;
      sRes = checkStorageWhole storage;
      rRes = checkRegistriesWhole registries;
    in
    {
      errors = cRes.errors ++ sRes.errors ++ rRes.errors;
      warnings = cRes.warnings ++ sRes.warnings ++ rRes.warnings;
    };
in
{
  inherit
    checkContainersWhole
    checkStorageWhole
    checkRegistriesWhole
    checkWhole
    ;
}
