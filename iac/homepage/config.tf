locals {
  grafana_url = "https://grafana.${var.server_base_domain}"
  # In-cluster only (no ingress): the kube-prometheus-stack release in iac/prometheus.
  prometheus_url = "http://kube-prometheus-stack-prometheus.prometheus.svc:9090"
}

resource "kubernetes_config_map_v1" "homepage_config_yamls" {
  metadata {
    name      = "homepage-config-yamls"
    namespace = kubernetes_namespace_v1.homepage.metadata[0].name
  }

  data = {
    "settings.yaml"  = <<-EOF
      # https://gethomepage.dev/configs/settings/
      title: ${var.server_base_domain} apps
      description: Apps and services on ${var.server_base_domain}
      # startUrl: PLACEHOLDER
      # background:
        # image: https://images.unsplash.com/photo-1502790671504-542ad42d5189?auto=format&fit=crop&w=2560&q=80 or /images/background.png
        # blur: sm
        # saturate: 50
        # brightness: 50
        # opacity: 50
      # cardBlur: sm
      # favicon: https://www.google.com/favicon.ico or ./favicon (path relative to /app/public)
      theme: dark
      color: slate
      # Groups come from the ingress module's `homepage` input (gethomepage.dev
      # annotations on each IngressRoute). A group missing here still shows, after these.
      layout:
        - Apps:
            style: row
            columns: 4
        - Observability:
            style: row
            columns: 4
        - Infrastructure:
            style: row
            columns: 4
        - Hardware:
            style: row
            columns: 4
      headerStyle: underlined
      # base: PLACEHOLDER
      language: en-gb
      # target: _blank
      providers:
      # openweathermap: openweathermapapikey
      # finnhub: yourfinnhubapikeyhere
      # longhorn:
        # url: https://longhorn.example.com
        # username: admin
        # password: LonghornPassword
      # quicklaunch:
        # searchDescriptions: true
        # hideInternetSearch: true
        # showSearchSuggestions: true
        # hideVisitURL: true
        # provider: google
      hideVersion: true
      showStats: false
      statusStyle: dot
      # instanceName: homepage # *****
      hideErrors: false
    EOF
    "bookmarks.yaml" = <<-EOF
    EOF
    "widgets.yaml"   = <<-EOF
      # https://gethomepage.dev/widgets/info/kubernetes/ - one node, so the cluster figures are the node's.
      - kubernetes:
          cluster:
            show: true
            cpu: true
            memory: true
            showLabel: true
            label: cluster
          nodes:
            show: false
    EOF
    # Apps come from IngressRoute annotations (see kubernetes.yaml); this file is only for
    # things without a route of their own. Same-named groups merge with the discovered ones.
    "services.yaml"   = <<-EOF
      - Observability:
          - Alerts:
              icon: alertmanager.png
              href: ${local.grafana_url}/alerting/groups?alertmanager=Prometheus%20Alertmanager
              description: Firing alerts
              widget:
                type: prometheusmetric
                url: ${local.prometheus_url}
                refreshInterval: 60000
                metrics:
                  - label: Critical
                    query: count(ALERTS{alertstate="firing",severity="critical",alertname!~"Trivy.*"}) or vector(0)
                  - label: Warning
                    query: count(ALERTS{alertstate="firing",severity="warning",alertname!~"Trivy.*"}) or vector(0)
                  # Image CVEs wait on chart releases, so they are counted apart.
                  - label: Image CVEs
                    query: count(ALERTS{alertstate="firing",alertname=~"Trivy.*"}) or vector(0)
          - Prometheus:
              icon: prometheus.png
              href: ${local.grafana_url}/explore
              description: Metrics (scrape targets)
              widget:
                type: prometheus
                url: ${local.prometheus_url}
      - Infrastructure:
          # No route: in-cluster only, for the org runners (iac/github-org-runners/cache.tf).
          - Actions cache:
              icon: github.png
              href: ${local.grafana_url}/d/actions-cache
              description: GitHub Actions cache for the org runners
              namespace: github-org-runners
              app: actions-cache
              podSelector: app.kubernetes.io/instance=actions-cache
              widget:
                type: prometheusmetric
                url: ${local.prometheus_url}
                refreshInterval: 60000
                metrics:
                  - label: Hit ratio (24h)
                    query: 100 * sum(increase(cache_requests_total{namespace="github-org-runners",result="hit"}[24h])) / sum(increase(cache_requests_total{namespace="github-org-runners"}[24h]))
                    format:
                      type: percent
                  - label: Stored
                    query: sum(cache_storage_bytes{namespace="github-org-runners"})
                    format:
                      type: bytes
    EOF
    "kubernetes.yaml" = <<-EOF
      # https://gethomepage.dev/configs/kubernetes/ - lists annotated IngressRoutes; RBAC in rbac.tf.
      mode: cluster
      ingress: false
      traefik: true
      gateway: false
    EOF
    "docker.yaml"     = <<-EOF
    EOF
    # Every skeleton file (src/skeleton in the image) must be here: Homepage copies a missing
    # one into /app/config, which is this read-only ConfigMap, and exits when that fails.
    "proxmox.yaml" = <<-EOF
    EOF
    "custom.css"   = <<-EOF
    EOF
    "custom.js"    = <<-EOF
    EOF
  }
}
