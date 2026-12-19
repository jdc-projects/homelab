# Sizing requests and limits

The cluster is one node (40 logical CPUs). Requests are what reserve capacity and decide
who gets CPU when the node is saturated, so keep them honest; limits only cap one
container's burst and reserve nothing.

- **Requests** (CPU and memory): ~7-day p95 of usage. Averaged usage data
  (`rate(container_cpu_usage_seconds_total[5m])`) is the right input here.
- **Memory limits**: ~1.5x the 30-day peak working set. Memory doesn't burst on a
  sub-second scale, so the same data works.
- **CPU limits: don't derive them from averaged usage alone.** The kernel enforces a CPU
  limit per 100ms period, and most processes here run several threads, so a container
  averaging 5m can need over 1 core for a few milliseconds (a scrape, a GC cycle, a queue
  poll). Limits set at 1.5x a 5-minute peak throttled dozens of containers.
  Size them from:
  - the 30-day peak of the **1-minute** rate, x1.5; and
  - for a container that already has a limit, its CFS throttling: the stall per throttled
    period, `increase(container_cpu_cfs_throttled_seconds_total) /
    increase(container_cpu_cfs_throttled_periods_total)`, gives the extra CPU it wanted;
    `limit + stall/0.1s`, x1.5, is the limit it needs. Measure on pods that have been up
    for 30+ minutes, or startup bursts skew it.
  - Containers with no limit yet have no throttling data: after setting one, wait ~30
    minutes and check throttling is under ~2% before moving on.
- **Verify after every change**: pods healthy *and* throttling low. `CPUThrottlingHigh`
  fires at >25% of periods for 15 minutes, so it surfaces after a rollout looks done.
