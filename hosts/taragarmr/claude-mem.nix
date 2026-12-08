# claude-mem sync hub for the devices' local claude-mem (cloud sync), reachable only over wg0 as
# https://cmem.krane.dev:37878 (Caddy TLS; desktops map the name to the wg0 IP).
# Devices keep generating memories locally; the hub stores and relays them. Secret
# claude-mem-hub/env: an env file with POSTGRES_USER, POSTGRES_PASSWORD, POSTGRES_DB, DATABASE_URL
# (to 127.0.0.1:5432), SYNC_TOKEN, SYNC_USER_ID and CMEM_INTERNAL_PROJECTOR_SECRET. Without the
# claude-mem-hub section no unit is defined. The hub needs a token verifier and a projector; the
# stub below answers both on loopback. Postgres publishes on 127.0.0.1 only; the hub and the stub
# use host networking because Docker's port publishing bypasses the firewall.
{
  config,
  lib,
  pkgs,
  hostName,
  ...
}@args:
let
  hostSecrets = import ../../lib/host-secrets.nix { inherit lib hostName; };
  version = "v17.1.1";
  src = pkgs.fetchFromGitHub {
    owner = "thedotmack";
    repo = "claude-mem";
    rev = version;
    hash = "sha256-rq2DOT2bhideprNX56BZ1NrXA9XxsmJ7LAH7Ra11zH8=";
  };
  image = "claude-mem-hub:${version}";
  envFile = config.sops.secrets."claude-mem-hub/env".path;
  docker = lib.getExe config.virtualisation.docker.package;
  stubUrl = "http://127.0.0.1:37879";
  restartForever = {
    unitConfig.StartLimitIntervalSec = 0;
    serviceConfig.RestartSec = 5;
  };
  hubPort = "37881";

  stub = pkgs.writeText "claude-mem-hub-stub.js" ''
    import { createHash, timingSafeEqual } from "node:crypto";
    const { SYNC_TOKEN, SYNC_USER_ID, CMEM_INTERNAL_PROJECTOR_SECRET: SECRET, STUB_HOST, STUB_PORT } = process.env;
    if (!SYNC_TOKEN || !SYNC_USER_ID || !SECRET || !STUB_HOST || !STUB_PORT) throw new Error("missing env");
    const digest = (s) => createHash("sha256").update(s ?? "").digest();
    const same = (a, b) => timingSafeEqual(digest(a), digest(b));
    const bearer = (req) => (req.headers.get("authorization") ?? "").replace(/^Bearer /, "");
    const status = (code) => new Response(null, { status: code });
    Bun.serve({
      hostname: STUB_HOST,
      port: Number(STUB_PORT),
      async fetch(req) {
        const { pathname } = new URL(req.url);
        if (req.method === "GET" && pathname === "/verify") {
          const id = req.headers.get("x-user-id");
          return same(bearer(req), SYNC_TOKEN) && same(id, SYNC_USER_ID) ? Response.json({ userId: id }) : status(401);
        }
        if (req.method === "POST" && pathname === "/project") {
          if (!same(bearer(req), SECRET)) return status(401);
          const body = await req.json().catch(() => null);
          if (body?.protocol_version !== 1 || body.epoch == null || body.through_seq == null) return status(400);
          return Response.json({ protocol_version: 1, epoch: body.epoch, projected_through_seq: body.through_seq });
        }
        return status(404);
      },
    });
  '';
in
{
  config = lib.mkIf (args.forceClaudeMem or false || hostSecrets.hasSection "claude-mem-hub") {
    sops.secrets."claude-mem-hub/env" = {
      owner = "root";
      mode = "0400";
    };

    systemd.tmpfiles.rules = [
      "d /srv/claude-mem-hub 0755 root root -"
      "d /srv/claude-mem-hub/postgres 0700 70 70 -"
    ];

    virtualisation.oci-containers.containers = {
      claude-mem-hub-postgres = {
        image = "postgres:17-alpine";
        environmentFiles = [ envFile ];
        ports = [ "127.0.0.1:5432:5432" ];
        volumes = [ "/srv/claude-mem-hub/postgres:/var/lib/postgresql/data" ];
      };

      claude-mem-hub-stub = {
        inherit image;
        pull = "never";
        environmentFiles = [ envFile ];
        environment = {
          STUB_HOST = "127.0.0.1";
          STUB_PORT = "37879";
        };
        cmd = [
          "bun"
          "run"
          "/stub.js"
        ];
        volumes = [ "${stub}:/stub.js:ro" ];
        extraOptions = [ "--network=host" ];
      };

      claude-mem-hub = {
        inherit image;
        pull = "never";
        environmentFiles = [ envFile ];
        environment = {
          HOST = "127.0.0.1";
          PORT = hubPort;
          TOKEN_VERIFY_URL = "${stubUrl}/verify";
          INTERNAL_PROJECTOR_URL = "${stubUrl}/project";
        };
        dependsOn = [
          "claude-mem-hub-postgres"
          "claude-mem-hub-stub"
        ];
        extraOptions = [ "--network=host" ];
      };
    };

    services.caddy.virtualHosts."cmem.krane.dev:37878".extraConfig = ''
      reverse_proxy 127.0.0.1:${hubPort}
    '';

    systemd.services = lib.mkMerge [
      {
        claude-mem-hub-image = {
          description = "Build the claude-mem sync hub ${version} docker image";
          after = [ "docker.service" ];
          requires = [ "docker.service" ];
          serviceConfig = {
            Type = "oneshot";
            RemainAfterExit = true;
          };
          script = ''
            ${docker} image inspect ${image} >/dev/null 2>&1 || ${docker} build -t ${image} ${src}/services/sync-api
          '';
        };
      }
      (lib.genAttrs
        (map (n: "docker-claude-mem-hub${n}") [
          "-postgres"
          "-stub"
          ""
        ])
        (_: {
          requires = [ "claude-mem-hub-image.service" ];
          after = [ "claude-mem-hub-image.service" ];
        })
      )
      { docker-claude-mem-hub = restartForever; }
    ];
  };
}
