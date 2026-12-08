job "pgadmin" {
  datacenters = ["${datacenter}"]
  type        = "service"

  group "pgadmin" {

    update {
      canary            = 1
      auto_promote      = true
      auto_revert       = true
      min_healthy_time  = "30s"
      healthy_deadline  = "5m"
      progress_deadline = "10m"
    }

    network {
      port "http" { to = 5050 }
    }

    service {
      name = "pgadmin"
      port = "http"
      tags = [
        "traefik.enable=true",
        "traefik.http.routers.pgadmin.entrypoints=websecure",
      ]

      check {
        type     = "http"
        path     = "/misc/ping"
        interval = "15s"
        timeout  = "3s"
      }
    }

    task "pgadmin" {
      driver = "docker"

      # Run as the same uid/gid that owns the other /mnt/volumes dirs
      user = "${uid}:${gid}"

      config {
        image = "dpage/pgadmin4:latest"
        ports = ["http"]
        volumes = [
          "/mnt/volumes/pgadmin:/var/lib/pgadmin",
          "/mnt/volumes/pgadmin/logs:/var/log/pgadmin"
        ]
      }

      env {
        # >1024 so the non-root user can bind it
        PGADMIN_LISTEN_PORT = "5050"
        # Initial admin password is read from a file, not an env var, so that
        # characters like "#" survive Nomad's env-file parsing.
        PGADMIN_DEFAULT_PASSWORD_FILE = "/secrets/pgadmin_password"
        # Pre-registers the existing postgres. Only applied on first init
        # (empty /var/lib/pgadmin); later edits are made in the UI.
        PGADMIN_SERVER_JSON_FILE = "/local/servers.json"
        TZ                       = "${timezone}"
      }

      resources {
        cpu    = 250
        memory = 512
      }

      template {
        env         = true
        destination = "secrets/pgadmin.env"
        data        = <<-EOF
        {{- with nomadVar "nomad/jobs/pgadmin" }}
        PGADMIN_DEFAULT_EMAIL={{ .PGADMIN_DEFAULT_EMAIL }}
        {{- end }}
        EOF
      }

      template {
        destination = "secrets/pgadmin_password"
        data        = "{{ with nomadVar \"nomad/jobs/pgadmin\" }}{{ .PGADMIN_DEFAULT_PASSWORD }}{{ end }}"
      }

      template {
        destination = "local/servers.json"
        data        = <<-EOF
        {
          "Servers": {
            "1": {
              "Name": "postgres",
              "Group": "Servers",
              "Host": "postgres.${tld}",
              "Port": 5432,
              "MaintenanceDB": "postgres",
              "Username": "postgres",
              "SSLMode": "prefer"
            }
          }
        }
        EOF
      }
    }
  }
}
