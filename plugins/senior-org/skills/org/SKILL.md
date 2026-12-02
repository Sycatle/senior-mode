---
name: org
description: Work on a product that spans several repositories - frame a change across them, split it into per-repository tickets in merge order, keep the contracts between them explicit, check and release them together, and share conventions across the organization. Use on "multi-repo", "plusieurs dépôts", "front et back", "the API and the app", "organization standards".
disable-model-invocation: true
---

# Org

A change that spans repositories fails in the seams: the API ships a field the app does not read yet, the
app deploys before the API it needs, two repositories drift into two conventions. Each repository is
rigorous on its own; the product needs the same rigor across them.

## Declare the product

In the repository where the product is framed (often the main app, or a dedicated one), list the others in
`.senior-mode/product`, one per line: `<name><TAB><path of its local clone>`. Then:

- `senior-mode org list`: the repositories, their current branch, where they are;
- `senior-mode org tickets [todo|doing|done|all]`: every repository's tickets, prefixed with its name;
- `senior-mode org check`: every repository's checks. Run it before merging a change to a shared contract.

## Frame across repositories

1. Frame the change once, for the product (`frame`, `spec`): the outcome, then what each repository must do.
2. **Contracts first.** Where two repositories meet (an API, an event, a shared package, a database), write
   down the contract and its version before the code: the schema, the compatibility rule, who owns it. The
   contract changes in a backward-compatible way, or with a deprecation period both sides can see.
3. **Order the tickets** so every merge leaves the product working: the producer adds before the consumer
   uses, the consumer stops using before the producer removes. Each ticket goes into its own repository's
   tracker (`senior-mode ticket add`, from that repository) and names the tickets it depends on.
4. **Release in the same order**, and check the product after each step, not only each repository.

Done when each repository has its tickets, the order is written down, and no step leaves a consumer
calling something that is not there.

## Shared conventions

Conventions that hold across the organization (commit format, review rules, security baseline, CI shape)
live once, in a shared place the repositories link to: the organization's `.github` repository, or an ADR
in the product repository. Each repository's instruction file points to it rather than copying it, so a
change is made once. On GitHub Free, organization rulesets are not available for private repositories:
apply `senior-mode devops` in each repository instead.
