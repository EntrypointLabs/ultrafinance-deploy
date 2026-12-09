# Turns the deploy repo's Actions variables ($v) and the secrets the workflow passes as STACK_SECRET_* into .env lines,
# single-quoted so compose reads them literally; empty values, deploy-only entries and SERVICE_VERSION (the workflow sets
# it to the image tag) are left out, and a quote or newline in a value stops the deploy.
($v + ($ENV | with_entries(select(.key | startswith("STACK_SECRET_")) | .key |= ltrimstr("STACK_SECRET_"))))
| to_entries[]
| select(.value != "")
| select(.key | test("^(DEPLOY_|KIT_TOKEN$|GITHUB_TOKEN$|github_token$|SERVICE_VERSION$)") | not)
| if (.value | test("['\n]")) then error("\(.key) holds a quote or a newline") else . end
| "\(.key)='\(.value)'"
