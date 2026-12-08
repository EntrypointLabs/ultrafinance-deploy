# Turns the deploy repo's Actions variables ($v) and secrets ($s) into .env lines, single-quoted so compose reads
# them literally; deploy-only entries and SERVICE_VERSION (the workflow sets it to the image tag) are left out, and a
# quote or newline in a value stops the deploy.
($v + $s)
| to_entries[]
| select(.key | test("^(DEPLOY_|KIT_TOKEN$|GITHUB_TOKEN$|github_token$|SERVICE_VERSION$)") | not)
| if (.value | test("['\n]")) then error("\(.key) holds a quote or a newline") else . end
| "\(.key)='\(.value)'"
