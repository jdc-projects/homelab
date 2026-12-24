# Requests and limits for the sentry chart, from observed usage: requests ~
# the 7-day p95, limits ~ 1.5x the 30-day peak, with CPU limits capped at 4
# cores so no single Sentry container can take a large share of the node.
#
# Exceptions:
# - snuba-api's memory limit is 1Gi, not the 30-day peak: one of its pods ran
#   away to 40Gi (its successors sit at ~130Mi), which a limit should stop.
#   workersMaxRss (MiB) stays below it, so a growing worker is replaced first.
# - launchpad's CPU limit is 1 core: its liveness probe starts Python (the image
#   has no shell), which takes over 5s at 250m, so it was restarted repeatedly.
# - memcached's cache is cut from the chart's 2048MB to 256MB (its 30-day peak
#   is ~85Mi), so its memory limit can stay small.
locals {
  sentry_resources = {
    sentry = {
      web                             = { resources = { requests = { cpu = "50m", memory = "2Gi" }, limits = { cpu = "4", memory = "3Gi" } } }
      taskBroker                      = { resources = { requests = { cpu = "50m", memory = "32Mi" }, limits = { cpu = "400m", memory = "128Mi" } } }
      taskScheduler                   = { resources = { requests = { cpu = "20m", memory = "384Mi" }, limits = { cpu = "750m", memory = "768Mi" } } }
      ingestConsumerAttachments       = { resources = { requests = { cpu = "15m", memory = "768Mi" }, limits = { cpu = "2500m", memory = "1536Mi" } } }
      ingestConsumerEvents            = { resources = { requests = { cpu = "20m", memory = "768Mi" }, limits = { cpu = "2500m", memory = "1536Mi" } } }
      ingestConsumerTransactions      = { resources = { requests = { cpu = "15m", memory = "768Mi" }, limits = { cpu = "1500m", memory = "1536Mi" } } }
      ingestOccurrences               = { resources = { requests = { cpu = "20m", memory = "384Mi" }, limits = { cpu = "1", memory = "768Mi" } } }
      ingestFeedback                  = { resources = { requests = { cpu = "15m", memory = "512Mi" }, limits = { cpu = "1500m", memory = "768Mi" } } }
      ingestMonitors                  = { resources = { requests = { cpu = "50m", memory = "768Mi" }, limits = { cpu = "1", memory = "1536Mi" } } }
      monitorsClockTasks              = { resources = { requests = { cpu = "15m", memory = "384Mi" }, limits = { cpu = "1", memory = "768Mi" } } }
      monitorsClockTick               = { resources = { requests = { cpu = "15m", memory = "384Mi" }, limits = { cpu = "1", memory = "768Mi" } } }
      metricsConsumer                 = { resources = { requests = { cpu = "15m", memory = "768Mi" }, limits = { cpu = "1500m", memory = "1536Mi" } } }
      uptimeResults                   = { resources = { requests = { cpu = "10m", memory = "384Mi" }, limits = { cpu = "1", memory = "768Mi" } } }
      postProcessForwardErrors        = { resources = { requests = { cpu = "20m", memory = "768Mi" }, limits = { cpu = "1250m", memory = "1536Mi" } } }
      postProcessForwardTransactions  = { resources = { requests = { cpu = "20m", memory = "768Mi" }, limits = { cpu = "1250m", memory = "1536Mi" } } }
      postProcessForwardIssuePlatform = { resources = { requests = { cpu = "20m", memory = "768Mi" }, limits = { cpu = "1250m", memory = "1536Mi" } } }
      processSpans                    = { resources = { requests = { cpu = "25m", memory = "768Mi" }, limits = { cpu = "1250m", memory = "1536Mi" } } }
      cleanup                         = { resources = { requests = { cpu = "10m", memory = "384Mi" }, limits = { cpu = "500m", memory = "768Mi" } } }
      # The chart merges workers[].resources over taskWorker.resources; the
      # other worker fields restate the chart defaults, since a list replaces.
      taskWorker = {
        workers = [
          { name = "default", brokerName = "default", brokerReplicas = 1, concurrency = 4, replicas = 1, resources = { requests = { cpu = "125m", memory = "2Gi" }, limits = { cpu = "4", memory = "3Gi" } } },
          { name = "ingest", brokerName = "ingest", brokerReplicas = 1, concurrency = 4, replicas = 1, resources = { requests = { cpu = "100m", memory = "2Gi" }, limits = { cpu = "4", memory = "3Gi" } } },
          { name = "long", brokerName = "long", brokerReplicas = 1, concurrency = 4, replicas = 1, resources = { requests = { cpu = "50m", memory = "1536Mi" }, limits = { cpu = "3", memory = "3Gi" } } },
          { name = "products", brokerName = "products", brokerReplicas = 1, concurrency = 4, replicas = 1, resources = { requests = { cpu = "60m", memory = "1536Mi" }, limits = { cpu = "4", memory = "3Gi" } } },
        ]
      }
    }
    snuba = {
      api                              = { workersMaxRss = 768, resources = { requests = { cpu = "10m", memory = "192Mi" }, limits = { cpu = "750m", memory = "1Gi" } } }
      consumer                         = { resources = { requests = { cpu = "20m", memory = "96Mi" }, limits = { cpu = "750m", memory = "192Mi" } } }
      eapItemsConsumer                 = { resources = { requests = { cpu = "20m", memory = "96Mi" }, limits = { cpu = "600m", memory = "192Mi" } } }
      outcomesConsumer                 = { resources = { requests = { cpu = "15m", memory = "96Mi" }, limits = { cpu = "4", memory = "192Mi" } } }
      outcomesAcceptedConsumer         = { resources = { requests = { cpu = "15m", memory = "96Mi" }, limits = { cpu = "600m", memory = "192Mi" } } }
      outcomesBillingConsumer          = { resources = { requests = { cpu = "20m", memory = "96Mi" }, limits = { cpu = "500m", memory = "192Mi" } } }
      replacer                         = { resources = { requests = { cpu = "10m", memory = "96Mi" }, limits = { cpu = "500m", memory = "192Mi" } } }
      metricsConsumer                  = { resources = { requests = { cpu = "20m", memory = "96Mi" }, limits = { cpu = "600m", memory = "192Mi" } } }
      subscriptionConsumerEapItems     = { resources = { requests = { cpu = "15m", memory = "96Mi" }, limits = { cpu = "750m", memory = "192Mi" } } }
      subscriptionConsumerEvents       = { resources = { requests = { cpu = "15m", memory = "96Mi" }, limits = { cpu = "750m", memory = "192Mi" } } }
      subscriptionConsumerMetrics      = { resources = { requests = { cpu = "15m", memory = "96Mi" }, limits = { cpu = "750m", memory = "192Mi" } } }
      subscriptionConsumerTransactions = { resources = { requests = { cpu = "15m", memory = "96Mi" }, limits = { cpu = "600m", memory = "192Mi" } } }
      replaysConsumer                  = { resources = { requests = { cpu = "20m", memory = "96Mi" }, limits = { cpu = "600m", memory = "192Mi" } } }
      transactionsConsumer             = { resources = { requests = { cpu = "20m", memory = "256Mi" }, limits = { cpu = "1", memory = "384Mi" } } }
      issueOccurrenceConsumer          = { resources = { requests = { cpu = "20m", memory = "256Mi" }, limits = { cpu = "1250m", memory = "384Mi" } } }
      groupAttributesConsumer          = { resources = { requests = { cpu = "20m", memory = "256Mi" }, limits = { cpu = "1", memory = "384Mi" } } }
    }
    relay = {
      resources = { requests = { cpu = "300m", memory = "384Mi" }, limits = { cpu = "2500m", memory = "1536Mi" } }
      init      = { resources = { requests = { cpu = "10m", memory = "32Mi" }, limits = { cpu = "500m", memory = "256Mi" } } }
    }
    launchpadTaskWorker = { resources = { requests = { cpu = "40m", memory = "768Mi" }, limits = { cpu = "1", memory = "1536Mi" } } }
    memcached = {
      config    = { memoryLimit = 256 }
      resources = { requests = { cpu = "10m", memory = "48Mi" }, limits = { cpu = "200m", memory = "320Mi" } }
    }
    externalKafka = {
      provisioning = { resources = { requests = { cpu = "10m", memory = "64Mi" }, limits = { cpu = "500m", memory = "256Mi" } } }
    }
  }
}
