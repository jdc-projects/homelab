# https://github.com/aquasecurity/trivy-operator/tree/main/deploy/helm
#
# Continuously scans every workload's container images for vulnerabilities
# and exposed secrets, and audits workload manifests for misconfigurations.
# Results are VulnerabilityReport / ExposedSecretReport / ConfigAuditReport
# CRs next to each workload (kubectl get vulnerabilityreports -A), rebuilt
# every 24h (OPERATOR_SCANNER_REPORT_TTL), plus Prometheus metrics on the
# operator's /metrics. It has no UI of its own: the Grafana dashboard is in
# dashboards/ and the alerts in iac/prometheus/rules/trivy.yaml.
#
# Values go through `values`, not `set`: helm splits `set` values on commas,
# and trivy.severity is a comma-separated list.

resource "helm_release" "trivy_operator" {
  name = "trivy-operator"

  repository = "https://aquasecurity.github.io/helm-charts/"
  chart      = "trivy-operator"
  version    = "0.39.0"

  namespace = kubernetes_namespace.trivy_operator.metadata[0].name

  # helm --wait also waits for trivy-server, and on first install its readiness
  # probe only passes once the vulnerability DB is downloaded.
  timeout = 600

  values = [
    yamlencode({
      operator = {
        # One trivy-server (StatefulSet) holds the vulnerability DB and serves
        # every scan job. The default is Standalone mode, where each scan job
        # downloads the DB into its own emptyDir.
        builtInTrivyServer = true

        # Off. On (the default) every scan also writes an SbomReport CR holding
        # the image's full CycloneDX bill of materials, which nothing here
        # reads: it is only needed for cluster-wide SBOM caching. It cost 89MB
        # of etcd for 328 reports - 4x the VulnerabilityReports themselves -
        # and for the bigger images the SBOM exceeded etcd's 1.5MB request
        # limit, so the operator logged "etcdserver: request is too large" and
        # rescanned those workloads forever. It is also what makes the scanner
        # enumerate every package (--list-all-pkgs), so scans are lighter too.
        sbomGenerationEnabled = false

        # One series per CVE per image (trivy_vulnerability_id) for the
        # dashboard's CVE table and the TrivyNewCriticalCVE alert. Cardinality
        # stays sane because only HIGH/CRITICAL fixed findings are recorded
        # (trivy.* below).
        metricsVulnIdEnabled = true

        # Both run the node-collector job, whose checks assume a kubeadm
        # layout (/etc/kubernetes, /var/lib/etcd, ...). k3s keeps all of that
        # under /var/lib/rancher/k3s, so the CIS reports would be a wall of
        # inapplicable failures. This also removes the job's hostPath mounts.
        infraAssessmentScannerEnabled = false
        clusterComplianceEnabled      = false

        # 2 instead of the chart's 10. This is a single node, and etcd lives on
        # the same volume (k3s/README.md) as the scan jobs' scratch space: each
        # job unpacks a whole image under /tmp, and with 10 in flight the
        # namespace wrote up to 170 MB/s and etcd p99 fsync/commit sat near 1s.
        # Failing scans also churn pods (one per workload), which at 10 wide
        # meant a pod every few seconds. ~270 workloads still finish in about
        # 30 minutes; reports are only rebuilt once a day.
        scanJobsConcurrentLimit = 2

        # 15m instead of the chart's 5m. A scan job older than this is deleted
        # where it stands, with nothing logged: the workload just never gets a
        # report. The convertx image took longer than 5m at the chart's 500m
        # CPU limit and was silently killed on every attempt.
        scanJobTimeout = "15m"
      }

      trivyOperator = {
        # This tag is not published on Docker Hub (or quay.io / ECR): the pod
        # runs from a copy cached on the node, so Trivy can never fetch it and
        # retries the rustfs-provision jobs forever.
        #
        # Patterns are filepath.Match globs applied AFTER the registry mirror
        # rewrite below, i.e. to "mirror.gcr.io/minio/mc:<tag>", so the
        # bare form never matches. The second pattern covers the rewritten
        # name on any registry host.
        excludeImages = "minio/mc:*,*/minio/mc:*"
      }

      trivy = {
        severity = "HIGH,CRITICAL"

        # trivy-server (the built-in server above). Requests ~ 7-day p95,
        # limits ~ 1.5x the 30-day peak.
        server = {
          resources = {
            requests = { cpu = "25m", memory = "96Mi" }
            limits   = { cpu = "1500m", memory = "384Mi" }
          }
        }

        # Fixed only. An unfixed finding is not actionable, and dropping them
        # keeps the reports (CRs in etcd, rebuilt daily) small.
        ignoreUnfixed = true

        # emptyDir instead of the 5Gi PVC the chart would otherwise claim: the
        # DB is a rebuildable cache, and the cluster has no default
        # StorageClass to bind it to.
        storageClassEnabled = false

        # Scan jobs pull image manifests and layers straight from the registry
        # (not through the node's containerd cache), and Docker Hub allows an
        # anonymous IP about 10 pulls an hour. Every docker.io scan past that
        # fails with "UNAUTHORIZED: authentication required", and with reports
        # rebuilt daily it would keep failing. mirror.gcr.io is a pull-through
        # cache of Docker Hub: no auth, no limit on cached images, and already
        # where this chart gets its own images and vulnerability DB. The key is
        # the normalised registry name - the operator rewrites
        # "busybox:stable" to "index.docker.io/library/busybox:stable" before
        # matching. Uncached images are fetched from Docker Hub on first
        # request and can occasionally return 429 until cached.
        registry = {
          mirror = {
            "index.docker.io" = "mirror.gcr.io"
          }
        }

        # Scan jobs generate the SBOM client-side, so memory scales with image
        # size: the chart's 500M limit OOM-killed the scan of the runner image.
        # CPU is raised from 500m so large images finish inside the job
        # timeout above; with 2 jobs at a time that is at most 2 cores.
        resources = {
          requests = {
            cpu    = "100m"
            memory = "256Mi"
          }
          limits = {
            cpu    = "2"
            memory = "2Gi"
          }
        }
      }

      serviceMonitor = {
        enabled = true

        # 60s instead of Prometheus's 30s global interval. The operator rebuilds
        # every series from its in-memory reports on each scrape, and with
        # metricsVulnIdEnabled that is ~49k samples taking ~2s of its CPU; the
        # data only changes when reports do (daily), so halving the scrapes
        # halves that cost for nothing lost.
        interval = "60s"
      }

      # The operator Deployment reads this top-level key for its own resources
      # (there is no operator.resources). Requests ~ 7-day p95 (with 60s
      # scrapes); CPU limit ~ 1.5x the 30-day peak. Memory limit stays 2Gi for
      # the report cache.
      resources = {
        requests = {
          cpu    = "75m"
          memory = "768Mi"
        }
        limits = {
          cpu    = "1250m"
          memory = "2Gi"
        }
      }
    })
  ]
}
