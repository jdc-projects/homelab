locals {
  crowdsec_enroll_tags = join(" ", [
    "k3s",
    "homelab",
  ])
}

# The LAPI reads two secrets from its environment at startup: ENROLL_KEY
# (console enrolment) and BOUNCER_KEY_traefik (which registers the Traefik
# bouncer's API key). They used to be lapi.env[i] entries on the release
# below. That was fine as far as `set`/`set_sensitive` go - one was in
# set_sensitive, the other's value is sensitivity-marked, and both rendered
# as "(sensitive value)" there - but the helm provider also mirrors the
# release's merged values into the computed `metadata.values`, and there it
# masks only set_sensitive values on plain map-key paths. An indexed path such
# as lapi.env[0].value is not masked, so both showed up in clear text in
# plan/apply output - and so in the deploy workflow's logs - on every change
# to the release. Keeping the values out of the release entirely is the only
# fix: the chart exposes lapi.envFrom, so the pod reads them from this Secret
# and the release only ever contains the Secret's name.
resource "kubernetes_secret_v1" "crowdsec_lapi_env" {
  metadata {
    name      = "crowdsec-lapi-env"
    namespace = kubernetes_namespace_v1.crowdsec.metadata[0].name
  }

  data = {
    ENROLL_KEY          = var.crowdsec_enroll_key
    BOUNCER_KEY_traefik = random_password.traefik_api_key.result
  }
}

resource "helm_release" "crowdsec" {
  name = "crowdsec"

  repository = "https://crowdsecurity.github.io/helm-charts"
  chart      = "crowdsec"
  version    = "0.24.3"

  namespace = kubernetes_namespace_v1.crowdsec.metadata[0].name

  timeout = 300

  set = [
    {
      name  = "config.config\\.yaml\\.local"
      value = <<-EOF
        api:
          server:
            auto_registration: # Activate if not using TLS for authentication or when using Appsec
              enabled: true
              token: "$${REGISTRATION_TOKEN}" # /!\ Do not modify this variable (auto-generated and handled by the chart)
              allowed_ranges:
                - "10.0.0.0/8"
      EOF
    },
    {
      name = "config.parsers.s00-raw.custom-cri-logs\\.yaml"
      # we have to set the filter to true to force it always to be used - some sort of mismatch between what k3s logging sets and what crowdsec expects
      # it should be safe, since all logs should be in this format, and we're only expecting to get logs from Traefik anyway
      # from: https://app.crowdsec.net/hub/author/crowdsecurity/log-parsers/cri-logs
      # check for updates occasionally
      value = <<-EOF
        filter: true
        onsuccess: next_stage
        name: crowdsecurity/cri-logs
        description: CRI logging format parser
        nodes:
          - grok:
              pattern: "^%%{TIMESTAMP_ISO8601:cri_timestamp} %%{WORD:stream} %%{WORD:logtag} %%{GREEDYDATA:message}"
              apply_on: Line.Raw
        statics:
          - parsed: "logsource"
            value: "cri"
          - target: evt.StrTime
            expression: evt.Parsed.cri_timestamp
          - parsed: program
            expression: evt.Line.Labels.program
          - meta: datasource_path
            expression: evt.Line.Src
          - meta: datasource_type
            expression: evt.Line.Module
      EOF
    },
    # ENROLL_KEY and BOUNCER_KEY_traefik used to be lapi.env[0] and
    # lapi.env[3] entries with their values in this list. They now come from
    # kubernetes_secret_v1.crowdsec_lapi_env below - see the comment on that
    # resource for why they must not be release values.
    {
      name  = "lapi.envFrom[0].secretRef.name"
      value = kubernetes_secret_v1.crowdsec_lapi_env.metadata[0].name
    },
    {
      name  = "lapi.env[0].name"
      value = "ENROLL_INSTANCE_NAME"
    },
    {
      name  = "lapi.env[0].value"
      value = "k3s-homelab"
    },
    {
      name  = "lapi.env[1].name"
      value = "ENROLL_TAGS"
    },
    {
      name  = "lapi.env[1].value"
      value = local.crowdsec_enroll_tags
    },
    {
      name  = "agent.acquisition[0].namespace"
      value = data.terraform_remote_state.traefik.outputs.traefik_namespace
    },
    {
      name  = "agent.acquisition[0].podName"
      value = "${data.terraform_remote_state.traefik.outputs.traefik_helm_release_name}-*"
    },
    {
      name  = "agent.acquisition[0].program"
      value = "traefik"
    },
    {
      name  = "agent.acquisition[0].poll_without_inotify"
      value = "true"
    },
    {
      name  = "agent.env[0].name"
      value = "COLLECTIONS"
    },
    {
      name  = "agent.env[0].value"
      value = "crowdsecurity/traefik"
    },
    {
      name  = "appsec.enabled"
      value = "true"
    },
    {
      name  = "appsec.acquisitions[0].source"
      value = "appsec"
    },
    {
      name  = "appsec.acquisitions[0].listen_addr"
      value = "0.0.0.0:7422"
    },
    {
      name  = "appsec.acquisitions[0].path"
      value = "/"
    },
    {
      name  = "appsec.acquisitions[0].appsec_config"
      value = "crowdsecurity/custom-appsec-config"
    },
    {
      name  = "appsec.acquisitions[0].labels.type"
      value = "appsec"
    },
    {
      # Each routine is one goroutine pulling from a shared queue, and a
      # routine finishes a request's out-of-band (CRS) scan - and, on a match,
      # its hand-off into the alert pipeline - before it takes the next
      # request. The chart default of 1 makes that a single serial worker for
      # every appsec-enabled route: one request that stalls there
      # head-of-line-blocks everything behind it until the bouncer times out
      # and fails closed with a 403 (reproduced 2026-12-04 on the coder OIDC
      # callback: a ~6s block at ~10% of one core, i.e. waiting, not
      # computing). A pool keeps one stuck routine from stalling the others.
      # The CPU limit stays 1000m: the pool removes the serialisation, it does
      # not raise the compute budget.
      name  = "appsec.acquisitions[0].routines"
      value = "4"
    },
    {
      name  = "appsec.env[0].name"
      value = "COLLECTIONS"
    },
    {
      name  = "appsec.env[0].value"
      value = "crowdsecurity/appsec-crs crowdsecurity/appsec-virtual-patching crowdsecurity/appsec-generic-rules"
    },
    {
      name  = "appsec.env[1].name"
      value = "APPSEC_RULES"
    },
    {
      # The appsec engine runs the CRS OOB body scans for every body-bearing
      # request on the edge. The chart default 500m limit let a single binary
      # upload body starve it past the bouncer's HTTP timeout, which then
      # fail-closed 403'd every edge request for the upload's duration
      # (reproduced 2026-10-29 - see the ocis entry in pre_eval below).
      name  = "appsec.resources.limits.cpu"
      value = "1000m"
    },
    {
      # base-config sets coraza body processors. The nextcloud CRS exclusion
      # plugin suppresses the well-known WebDAV/file-upload CRS false positives
      # on ownCloud/Nextcloud-style apps (OCIS shares the /remote.php/dav/*
      # surface). It is path-scoped, so only OCIS is relaxed.
      name  = "appsec.env[1].value"
      value = "crowdsecurity/base-config crowdsecurity/crs-exclusion-plugin-nextcloud"
    },
    {
      name  = "lapi.metrics.serviceMonitor.enabled"
      value = "true"
    },
    {
      name  = "agent.metrics.serviceMonitor.enabled"
      value = "true"
    },
    {
      # The engine's own request counters, in-band/out-of-band latency
      # histograms and per-rule hit counters live on the appsec pod's :6060.
      # Nothing scraped them, which is why the 2026-12-04 fail-closed 403 had
      # to be reconstructed from Traefik's access log.
      name  = "appsec.metrics.serviceMonitor.enabled"
      value = "true"
    },
    {
      # Not tied to the appsec incident above: 1000m throttled ~2% of periods
      # at idle (short multi-threaded bursts), so it is sized from that.
      name  = "lapi.resources.limits.cpu"
      value = "2"
    },
    # The rest sized from usage: requests ~ 7-day p95, memory limits ~ 1.5x
    # the 30-day peak. The appsec 1000m CPU limit above stays as documented.
    { name = "lapi.resources.requests.cpu", value = "40m" },
    { name = "lapi.resources.requests.memory", value = "64Mi" },
    { name = "lapi.resources.limits.memory", value = "256Mi" },
    { name = "appsec.resources.requests.cpu", value = "10m" },
    { name = "appsec.resources.requests.memory", value = "128Mi" },
    { name = "appsec.resources.limits.memory", value = "384Mi" },
    { name = "agent.resources.requests.cpu", value = "15m" },
    { name = "agent.resources.requests.memory", value = "96Mi" },
    { name = "agent.resources.limits.cpu", value = "300m" },
    { name = "agent.resources.limits.memory", value = "192Mi" },
    {
      name  = "lapi.persistentVolume.data.existingClaim"
      value = kubernetes_persistent_volume_claim_v1.crowdsec["lapi-data"].metadata[0].name
    },
    {
      name  = "lapi.persistentVolume.config.existingClaim"
      value = kubernetes_persistent_volume_claim_v1.crowdsec["lapi-config"].metadata[0].name
    },
  ]

  postrender = {
    binary_path = "${path.module}/postrender.sh"
    # Ignored by the script: the provider only compares this block, so without
    # the hash an edit to the script would never be rolled out.
    args = [filesha256("${path.module}/postrender.sh")]
  }

  # The AppSec config must be passed via `values` (a rendered values file),
  # never the `set` list: helm parses `set` values with --set/strvals
  # semantics, which splits values on commas. YAML containing commas gets
  # silently truncated at the first comma (this previously amputated the idp
  # token-endpoint entry mid-comment) or fails to apply outright
  # ("key ... has no value (cannot end with ,)").
  values = [<<-YAML
    appsec:
      # The bouncer fails closed, so every second without an engine 403s the
      # whole edge. It keeps no state: bring the new one up first (the chart
      # defaults to Recreate), and only call it ready once the engine itself
      # is listening, not just the metrics endpoint.
      strategy:
        type: RollingUpdate
        rollingUpdate:
          maxSurge: 1
          maxUnavailable: 0
      startupProbe:
        httpGet: null
        tcpSocket:
          port: 7422
        periodSeconds: 1
        failureThreshold: 300
      readinessProbe:
        httpGet: null
        tcpSocket:
          port: 7422
        periodSeconds: 5
      rules:
        # Tells CRS what normal OCIS traffic looks like. CRS runs out of band,
        # so a false positive blocks nothing by itself, but six of them ban the
        # user's IP from the whole edge for 4h (happened 2026-12-22 from just
        # browsing folders). The Nextcloud plugin does not cover this: it knows
        # /remote.php/..., and OCIS web uses /dav/spaces/... and /graph/...
        #
        # Must be listed before crowdsecurity/crs in outofband_rules: CRS only
        # sets its default tx.allowed_methods when nothing has set it already.
        ocis-crs-exclusions.yaml: |
          name: custom/ocis-crs-exclusions
          description: CRS exclusions for OCIS
          seclang_rules:
            # WebDAV methods (911100), on the WebDAV paths only. The content
            # type there is the uploaded file's own, so 920420 cannot apply.
            - |
              SecRule REQUEST_HEADERS:Host "@streq files.${var.server_base_domain}" "id:10100,phase:1,pass,t:none,t:lowercase,nolog,chain"
              SecRule REQUEST_FILENAME "@rx ^/(?:dav|remote\.php/(?:dav|webdav))(?:/|$)" "t:none,ctl:ruleRemoveById=920420,setvar:'tx.allowed_methods=GET HEAD POST OPTIONS PUT DELETE PROPFIND PROPPATCH MKCOL COPY MOVE LOCK UNLOCK REPORT SEARCH'"
            # Resumable (TUS) uploads: PATCH with application/offset+octet-stream.
            - |
              SecRule REQUEST_HEADERS:Host "@streq files.${var.server_base_domain}" "id:10101,phase:1,pass,t:none,t:lowercase,nolog,chain"
              SecRule REQUEST_FILENAME "@rx ^/data(?:/|$)" "t:none,ctl:ruleRemoveById=920420,setvar:'tx.allowed_methods=GET HEAD POST OPTIONS PATCH DELETE'"
            # Graph API: REST methods, and OData's $orderby parameter, whose
            # name looks like MongoDB's $or (942290). Only the name is exempt:
            # its value and every other parameter are still inspected.
            - |
              SecRule REQUEST_HEADERS:Host "@streq files.${var.server_base_domain}" "id:10102,phase:1,pass,t:none,t:lowercase,nolog,chain"
              SecRule REQUEST_FILENAME "@rx ^/graph/" "t:none,ctl:ruleRemoveTargetById=942290;ARGS_NAMES:$orderby,setvar:'tx.allowed_methods=GET HEAD POST OPTIONS PUT PATCH DELETE'"
      configs:
        custom-appsec-config.yaml: |
          name: crowdsecurity/custom-appsec-config
          default_remediation: ban
          inband_rules:
            - crowdsecurity/base-config
            - crowdsecurity/vpatch-*
            - crowdsecurity/generic-*
          outofband_rules:
            - custom/ocis-crs-exclusions
            - crowdsecurity/crs
          on_load:
            - apply:
                # Truncate (don't block) oversized request bodies so large uploads
                # never get auto-banned by the body-size guard.
                - SetBodySizeExceededAction("partial")
                - SetMaxBodySize(52428800)
          pre_eval:
            # Each filter MUST be scoped to the app hostname via req.Host so it
            # does not leak to other apps sharing the same AppSec engine. Add
            # new entries when an app has request bodies that trip CRS rules.
            #
            # Root cause of that whole class, for whoever adds the next entry:
            # CRS 901340 sets forceRequestBodyVariable on any body whose
            # Content-Type is not form/multipart/XML/JSON, and Coraza - which
            # has no processor for such a type - then forces the URLENCODED
            # one (ProcessRequestBody in internal/corazawaf/transaction.go,
            # same in CrowdSec's fork). The raw bytes are split on & and = into
            # ARGS and scored as form fields, so every binary or text/plain
            # body on every app is a false positive waiting to happen; the
            # per-app entries below are the symptoms. If they keep growing, the
            # option is to drop 901340 for all traffic instead (a host-agnostic
            # pre_eval: RemoveOutBandRuleByID(901340)): bodies of unrecognised
            # types are then not parsed at all. Form/JSON/XML/multipart are
            # unaffected. Trade-off: that parsing is also accidental coverage
            # of odd-content-type text bodies (a Next.js server action becomes
            # one big arg name that CRS scans), so it narrows cover on purpose,
            # and it breaks the pin-req.Host rule above by design. Do it as its
            # own change, watching the Overview dashboard's rule-hit panel.
            # ocis: WebDAV/file-upload surface, served at files.<domain> (see
            # local.ocis_domain in iac/ocis/ocis.tf - NOT ocis.<domain>; an
            # earlier revision of this filter matched the wrong hostname, so
            # the exemption never fired for any request). The web client
            # creates uploads with POST /dav/spaces/... (older builds:
            # /remote.php/dav/spaces/...) and desktop/legacy clients via
            # /remote.php/dav or /remote.php/webdav (plus the short /dav/
            # alias), so ALL of those prefixes must be matched.
            # Bodies are raw file bytes: CRS inspection adds nothing there and
            # its OOB scan of a binary upload stalled the appsec runner past
            # the bouncer's timeout, fail-closing (403) ALL edge traffic for
            # the upload's duration and cascading into OCIS auth failures
            # (reproduced 2026-10-29, X-Request-Id
            # 0c7ef6b7-b6ec-410d-ba20-a502529024ef). The surface is protected
            # by OCIS's own OIDC bearer auth.
            #
            # /data too (2026-12-31): the creation POST returns a Location of
            # /data/<jwt> and that is where the file bytes actually go - PATCH,
            # Content-Type application/offset+octet-stream, one per file or
            # chunk. It was missing here, so 22 payslip PDFs uploaded via the
            # web client scored on every chunk (920270/921150/932130: see the
            # root-cause note above) and the 6th banned the home IP for 4h -
            # the 403 only showed up ~50s later, on the next page load. The
            # 10101 CRS exclusion already knows /data, but it only fixes
            # method/content-type scoring, not the body parsing. The bare /data
            # is matched too, for parity with 10101's ^/data(?:/|$); a bodyless
            # GET is unaffected either way.
            - filter: req.Host == "files.${var.server_base_domain}" && (req.URL.Path startsWith "/dav/" || req.URL.Path startsWith "/remote.php/dav/" || req.URL.Path startsWith "/remote.php/webdav/" || req.URL.Path == "/data" || req.URL.Path startsWith "/data/")
              apply:
                - DisableBodyInspection()
            # ocis: this Dell UnityVSA patch blocks any path with /misc/ and a $
            # in it. Every OCIS space ID has a $, so it 403s everything inside
            # a folder named "Misc". OCIS is not a UnityVSA.
            - filter: IsInBand && req.Host == "files.${var.server_base_domain}"
              apply:
                - RemoveInBandRuleByName("crowdsecurity/vpatch-CVE-2025-36604")
            # outline: rich-text document bodies (markdown/HTML-ish drafts) trip
            # the CRS OOB rules. It is served at notes.<domain> (see
            # local.outline_domain in iac/outline/outline.tf) - NOT
            # outline.<domain>. This filter pinned "outline.<domain>", a
            # hostname nothing serves, from the day it was written, so the
            # exemption never fired for any request and Outline's
            # document/attachment bodies stayed fully CRS-inspected (same class
            # of bug as the ocis entry above). The surface is protected by
            # Outline's own OIDC bearer auth.
            - filter: req.Host == "notes.${var.server_base_domain}" && ((req.URL.Path startsWith "/api/documents") || (req.URL.Path startsWith "/api/attachments") || (req.URL.Path startsWith "/api/hooks"))
              apply:
                - DisableBodyInspection()
            - filter: req.Host == "assets-notes.${var.server_base_domain}"
              apply:
                - DisableBodyInspection()
            - filter: req.Host == "grafana.${var.server_base_domain}" && req.URL.Path startsWith "/api/ds/query"
              apply:
                - DisableBodyInspection()
            # coder workspace apps (opencode--…-coder.<domain>): the OpenCode web
            # terminal PUTs /api/pty/<id> terminal-size updates. CRS only allows
            # GET/POST/HEAD/DELETE by default, so 911100 scores every PUT, 949110
            # trips on the anomaly score and crowdsec-appsec-outofband bans the
            # user's IP from ~6 terminal resizes (reproduced 2026-10-28 - the ban
            # then 403s every coder.jd-chapman.dev route incl. /cli-auth). Drop
            # ONLY the method rule, and only for PUTs under /api/pty/ on opencode
            # workspace-app hosts; every other CRS/vpatch rule stays active there.
            - filter: IsOutBand && req.Host startsWith "opencode--" && req.Host endsWith "-coder.${var.server_base_domain}" && req.Method == "PUT" && req.URL.Path startsWith "/api/pty/"
              apply:
                - RemoveOutBandRuleByID(911100)
          on_match:
            # Scoped CRS exceptions for hosts/paths where legitimate traffic trips CRS
            # rules. Same scoping rule as pre_eval: every filter must pin req.Host.
            # cap: host-wide — captcha service whose sensitive endpoints already
            # require a secret key; dashboard assets and base64 challenge/redeem
            # tokens false-positive CRS body inspection (933120 et al).
            - filter: req.Host == "cap.${var.server_base_domain}"
              apply:
                - CancelAlert()
                - CancelEvent()
                - SetRemediation("allow")
            # idp: OIDC token endpoint only — client-credentials/token POST bodies
            # (secrets, opaque tokens) trip CRS; keep CRS active on the rest of idp.
            - filter: req.Host == "idp.${var.server_base_domain}" && req.URL.Path endsWith "/protocol/openid-connect/token"
              apply:
                - CancelAlert()
                - CancelEvent()
                - SetRemediation("allow")
            # idp: Keycloak Admin REST API — already gated by a master-realm bearer
            # token; its JSON bodies (user credentials, client secrets) false-positive
            # the out-of-band CRS rules (crowdsec-appsec-outofband), banning the home
            # IP and cascading into other services' deploys. Path-scoped: the rest
            # of idp keeps full CRS.
            - filter: req.Host == "idp.${var.server_base_domain}" && req.URL.Path startsWith "/admin/"
              apply:
                - CancelAlert()
                - CancelEvent()
                - SetRemediation("allow")
            # xitter (dev + prod): presigned image-upload surface only (RustFS via
            # the edge) — binary image bytes and chunked/multipart presign payloads
            # false-positive the out-of-band CRS body rules (933120 et al on
            # non-HTML bodies, same class as the cap entry). The surface is already
            # guarded by per-object presigned-URL signatures, so body inspection
            # adds nothing; CRS stays fully active on every other path on both hosts.
            - filter: (req.Host == "xitter-dev.${var.server_base_domain}" || req.Host == "xitter.${var.server_base_domain}") && req.URL.Path startsWith "/xitter-media/"
              apply:
                - CancelAlert()
                - CancelEvent()
                - SetRemediation("allow")
            # xitter (dev + prod): Next.js server actions POST to page URLs
            # with Content-Type: text/plain + a Next-Action header - the App
            # Router's mutation transport, not an attack. CRS's allowed
            # content types exclude text/plain (920420) and the action body
            # has no CRS processor (901340), so every like/compose click
            # scores and 10 events in 2min ban a normal user (reproduced
            # 2026-08-29). Scoped to POST + the marker header on the two
            # hosts; the app's own zod-contract validation is the primary
            # defense, all other traffic keeps full CRS.
            - filter: (req.Host == "xitter-dev.${var.server_base_domain}" || req.Host == "xitter.${var.server_base_domain}") && req.Method == "POST" && req.Header.Get("Next-Action") != ""
              apply:
                - CancelAlert()
                - CancelEvent()
                - SetRemediation("allow")
  YAML
  ]

  set_sensitive = [
    {
      name  = "secrets.username"
      value = random_password.crowdsec_agent_username.result
    },
    {
      name  = "secrets.password"
      value = random_password.crowdsec_agent_password.result
    },
    {
      name  = "lapi.secrets.csLapiSecret"
      value = random_password.crowdsec_lapi_secret.result
    },
    {
      name  = "lapi.secrets.registrationToken"
      value = random_password.crowdsec_registration_token.result
    },
  ]
}
