# senior-mode

[English](README.md) · **Français**

La rigueur d'une équipe d'ingénieurs seniors pour les agents de code : cadrage, tickets, specs et ADR,
TDD, commits, vérification, revue, sécurité et outillage de livraison. Il marche dans tout harness qui lit
les Agent Skills et exploite chacun à fond : Claude Code, opencode et Tomorrow Code. Un paquet Codex CLI
est aussi généré, mais pas éprouvé en session réelle.

senior-mode ne fait pas tourner vos agents : l'autonomie appartient au harness
([ADR 0035](docs/adr/0035-v2-rigor-core-and-modules.md), [vision](docs/vision.md)).

## Installation

Claude Code (Tomorrow Code lit les mêmes plugins) :

```
claude plugin marketplace add Sycatle/senior-mode
claude plugin install senior-mode@senior-mode
claude plugin install senior-security@senior-mode   # modules optionnels
claude plugin install senior-devops@senior-mode
claude plugin install senior-legacy@senior-mode
claude plugin install senior-ui@senior-mode
claude plugin install senior-org@senior-mode
```

opencode ou Codex CLI, depuis un clone : `bin/senior-mode install opencode` (ou `codex`, `--project` pour
le seul dépôt courant) ; il lie aussi `senior-mode` dans `~/.local/bin`. Puis, dans chaque dépôt :
`senior-mode setup` installe les hooks git.

## Contenu

- **Noyau** (`senior-mode`) : des skills pour cadrer (`frame`, `grill`, `spec`, `adr`, `triage`, `ready`,
  `to-tickets`), livrer (`tdd`, `commit`, `verify`, `review`, `debug`, `design`) et suivre (`status`,
  `docs`, `retro`) ; un reviewer en contexte neuf ; les gardes (Conventional Commits, scan de secrets, pas
  de push direct sur la branche par défaut) dans git et dans le harness ; `senior-mode check` et
  `senior-mode ticket` sur `docs/backlog.md` ou un GitHub Project.
- **`senior-security`** : une revue de sécurité du point de vue d'un attaquant, `senior-mode audit`
  (auditeurs de dépendances), `senior-mode protected` (zones qui demandent un humain).
- **`senior-devops`** : `senior-mode devops plan|apply [--local]` : une CI qui lance `senior-mode check`,
  CODEOWNERS, release-please et un ruleset qui exige une pull request.
- **`senior-legacy`** : reprendre un code existant : `senior-mode hotspots`, tests de caractérisation, la
  dette en tickets, et `senior-mode ratchet` pour des métriques qui ne peuvent que s'améliorer.
- **`senior-ui`** : vérifier une interface comme un utilisateur la rencontre : des parcours en tests de bout
  en bout, `senior-mode shots` sur trois largeurs en clair et en sombre, l'accessibilité, et un agent navigateur.
- **`senior-org`** : un produit sur plusieurs dépôts : `.senior-mode/product`, `senior-mode org
  tickets|check` sur tous, le cadrage transverse, les contrats et l'ordre des releases.

Chaque skill attend d'être appelé, sauf `commit` et `verify`. `senior-mode help` liste les commandes.

## GitHub Free

Tout marche avec un compte gratuit. Deux limites, que `senior-mode devops` signale quand il les rencontre :

- Un dépôt **privé** n'a ni ruleset ni protection de branche : les hooks git sont alors la garde contre un
  push direct, et `devops apply` les installe.
- Actions sur un dépôt privé consomme les minutes du compte ; sans Actions, `--local` garde la vérification
  dans `senior-mode check` avant chaque fusion, et aucun statut requis ne bloque les pull requests.

La v1 (le daemon autonome) reste au tag `senior-mode--v0.9.0`.

## Licence

MIT. Voir [LICENSE](LICENSE). Changements : [CHANGELOG.md](CHANGELOG.md).
