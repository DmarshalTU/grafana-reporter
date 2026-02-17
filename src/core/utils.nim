## Utility Functions
##
## Common utility functions for environment access and configuration.

import std/os


proc getEnvVar*(key: string, default: string = ""): string =
  ## Get environment variable with a default fallback.
  ##
  ## Useful for configuration values that may be provided via
  ## environment variables (e.g., API keys, service URLs).
  getEnv(key, default)
