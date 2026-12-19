# Local setup

## Provider plugin cache

**Provider plugins come from a shared cache.** `~/.terraformrc` sets `plugin_cache_dir` to
`~/.terraform.d/plugin-cache` (both `tofu` and `terraform` read it; a `~/.tofurc` would take
precedence over it). `tofu init` downloads each provider version once and symlinks it into the
module's `.terraform/`. Create both on a new machine. Without that setting, every `init`
downloads a private copy of each provider into the module (about 125 MB per module); across
~50 modules that had grown to 13 GB. `.terraform/` dirs hold no state and are safe to delete —
the module just needs `tofu init` again:
```bash
find iac k3s -type d -name .terraform -prune -exec rm -rf {} +
```
The cache never prunes itself; delete unused provider versions under
`~/.terraform.d/plugin-cache/` by hand when it grows.
