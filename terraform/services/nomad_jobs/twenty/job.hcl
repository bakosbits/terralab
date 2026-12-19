job "twenty" {
  datacenters = ["${datacenter}"]
  type        = "service"

  group "twenty" {

    update {
      canary            = 1
      auto_promote      = true
      auto_revert       = true
      min_healthy_time  = "30s"
      healthy_deadline  = "10m"
      progress_deadline = "15m"
    }

    network {
      port "http" { to = 3000 }
      # Dedicated Redis for Twenty. Dynamic host port, same number inside the container.
      port "redis" {}
    }

    service {
      name = "twenty"
      port = "http"
      tags = [
        "traefik.enable=true",
        "traefik.http.routers.twenty.rule=Host(`crm.bakos.me`)",
        "traefik.http.routers.twenty.entrypoints=websecure",
        "traefik.http.routers.twenty.middlewares=auth",        
      ]

      check {
        type     = "http"
        path     = "/healthz"
        interval = "15s"
        timeout  = "3s"
      }
    }

    # ---------------------------------------------------------------
    # Pre-init: create / update the role and database in the existing
    # postgres. Idempotent - safe to run on every deploy.
    # ---------------------------------------------------------------
    task "db-init" {
      driver = "docker"

      lifecycle {
        hook    = "prestart"
        sidecar = false
      }

      config {
        image   = "postgres:18.1"
        command = "/bin/bash"
        args    = ["/local/db-init.sh"]
      }

      resources {
        cpu    = 100
        memory = 128
      }

      # Non-secret connection settings only. Secrets go through files below because
      # Nomad's env-file parser treats "#" as an inline comment and truncates values.
      template {
        env         = true
        destination = "secrets/db-init.env"
        data        = <<-EOF
        {{- with nomadVar "nomad/jobs/twenty" }}
        PGHOST=postgres.${tld}
        PGPORT=5432
        PGUSER={{ .POSTGRES_ADMIN_USER }}
        PGDATABASE=postgres
        TWENTY_DB_NAME={{ .TWENTY_DB_NAME }}
        TWENTY_DB_USER={{ .TWENTY_DB_USER }}
        {{- end }}
        EOF
      }

      template {
        destination = "secrets/admin_password"
        data        = "{{ with nomadVar \"nomad/jobs/twenty\" }}{{ .POSTGRES_ADMIN_PASSWORD }}{{ end }}"
      }

      template {
        destination = "secrets/twenty_db_password"
        data        = "{{ with nomadVar \"nomad/jobs/twenty\" }}{{ .TWENTY_DB_PASSWORD }}{{ end }}"
      }

      template {
        destination = "local/db-init.sh"
        perms       = "0755"
        data        = <<-EOF
        #!/bin/bash
        set -euo pipefail

        # Read secrets verbatim from files (no env-file parsing / comment stripping).
        PGPASSWORD="$(cat /secrets/admin_password)"
        TWENTY_DB_PASSWORD="$(cat /secrets/twenty_db_password)"
        export PGPASSWORD

        echo "Waiting for postgres at $PGHOST:$PGPORT..."
        for i in $(seq 1 60); do
          pg_isready -q && break
          sleep 5
        done
        pg_isready

        # Role: create if missing, otherwise re-sync the password.
        # Database: create if missing, otherwise re-assert ownership.
        psql -v ON_ERROR_STOP=1 \
          -v db="$TWENTY_DB_NAME" -v usr="$TWENTY_DB_USER" -v pw="$TWENTY_DB_PASSWORD" <<'SQL'
        SELECT format('CREATE ROLE %I LOGIN PASSWORD %L', :'usr', :'pw')
          WHERE NOT EXISTS (SELECT FROM pg_roles WHERE rolname = :'usr') \gexec
        SELECT format('ALTER ROLE %I WITH LOGIN PASSWORD %L', :'usr', :'pw') \gexec
        SELECT format('CREATE DATABASE %I OWNER %I', :'db', :'usr')
          WHERE NOT EXISTS (SELECT FROM pg_database WHERE datname = :'db') \gexec
        SELECT format('ALTER DATABASE %I OWNER TO %I', :'db', :'usr') \gexec
        SQL

        # Extensions Twenty's migrations expect (needs the admin role).
        psql -v ON_ERROR_STOP=1 -d "$TWENTY_DB_NAME" <<'SQL'
        CREATE EXTENSION IF NOT EXISTS "uuid-ossp";
        CREATE EXTENSION IF NOT EXISTS unaccent;
        SQL

        echo "Database $TWENTY_DB_NAME ready."
        EOF
      }
    }

    # ---------------------------------------------------------------
    # Dedicated Redis (sidecar: starts before the app, runs alongside)
    # ---------------------------------------------------------------
    task "redis" {
      driver = "docker"

      lifecycle {
        hook    = "prestart"
        sidecar = true
      }

      config {
        image   = "redis:7-alpine"
        ports   = ["redis"]
        command = "/bin/sh"
        args = [
          "-c",
          "exec redis-server --port \"$NOMAD_PORT_redis\" --requirepass \"$REDIS_PASSWORD\" --appendonly yes --dir /data --maxmemory-policy noeviction"
        ]
        volumes = [
          "/mnt/volumes/twenty/redis:/data"
        ]
      }

      resources {
        cpu    = 100
        memory = 256
      }

      template {
        env         = true
        destination = "secrets/redis.env"
        data        = <<-EOF
        {{- with nomadVar "nomad/jobs/twenty" }}
        REDIS_PASSWORD={{ .REDIS_PASSWORD }}
        {{- end }}
        EOF
      }
    }

    # ---------------------------------------------------------------
    # Twenty server (runs DB migrations on start)
    # ---------------------------------------------------------------
    task "server" {
      driver = "docker"

      config {
        image = "twentycrm/twenty:v2.72.0"
        ports = ["http"]
        volumes = [
          "/mnt/volumes/twenty/storage:/app/packages/twenty-server/.local-storage"
        ]
      }

      env {
        NODE_PORT             = "3000"
        STORAGE_TYPE          = "local"
        DISABLE_DB_MIGRATIONS = "false"
        TZ                    = "${timezone}"
        LOGIC_FUNCTION_TYPE                            = "LOCAL"
        LOGIC_FUNCTION_LOCAL_MAX_CONCURRENT_EXECUTIONS = "2"
        LOGIC_FUNCTION_LOCAL_MAX_OLD_SPACE_SIZE_MB     = "256"
      }

      resources {
        cpu    = 1000
        memory = 2048
      }

      template {
        env         = true
        destination = "secrets/twenty.env"
        data        = <<-EOF
        {{- with nomadVar "nomad/jobs/twenty" }}
        PG_DATABASE_URL={{ .PG_DATABASE_URL }}
        APP_SECRET={{ .APP_SECRET }}
        SERVER_URL={{ .SERVER_URL }}
        REDIS_URL=redis://:{{ .REDIS_PASSWORD | urlquery }}@{{ env "NOMAD_ADDR_redis" }}
        {{- end }}
        EOF
      }
    }

    # ---------------------------------------------------------------
    # Twenty worker (background jobs via the same Redis/DB)
    # ---------------------------------------------------------------
    task "worker" {
      driver = "docker"

      config {
        image = "twentycrm/twenty:v2.72.0"
        command = "yarn"
        args    = ["worker:prod"]
        volumes = [
          "/mnt/volumes/twenty/storage:/app/packages/twenty-server/.local-storage"
        ]
      }

      env {
        STORAGE_TYPE                   = "local"
        DISABLE_DB_MIGRATIONS          = "true"
        DISABLE_CRON_JOBS_REGISTRATION = "true"
        TZ                             = "${timezone}"
        LOGIC_FUNCTION_TYPE                            = "LOCAL"
        LOGIC_FUNCTION_LOCAL_MAX_CONCURRENT_EXECUTIONS = "2"
        LOGIC_FUNCTION_LOCAL_MAX_OLD_SPACE_SIZE_MB     = "256"
        
      }

      resources {
        cpu    = 500
        memory = 1024
      }

      template {
        env         = true
        destination = "secrets/twenty.env"
        data        = <<-EOF
        {{- with nomadVar "nomad/jobs/twenty" }}
        PG_DATABASE_URL={{ .PG_DATABASE_URL }}
        APP_SECRET={{ .APP_SECRET }}
        SERVER_URL={{ .SERVER_URL }}       
        REDIS_URL=redis://:{{ .REDIS_PASSWORD | urlquery }}@{{ env "NOMAD_ADDR_redis" }}
        {{- end }}
        EOF
      }
    }
  }
}
