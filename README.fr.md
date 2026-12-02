# senior-mode

[English](README.md) · **Français**

La rigueur d'une équipe d'ingénieurs seniors pour les agents de code : cadrage, tickets, specs et ADR,
TDD, commits, vérification, revue et sécurité. Il marche dans tout harness qui lit les Agent Skills et
exploite chacun à fond : Claude Code, opencode et Tomorrow Code. Un paquet Codex CLI est aussi généré,
mais pas éprouvé en session réelle.

senior-mode ne fait pas tourner vos agents : l'autonomie appartient au harness.

## État

La v2 est reconstruite à partir d'un petit noyau ([ADR 0035](docs/adr/0035-v2-rigor-core-and-modules.md)) ;
l'avancement est dans [docs/backlog.md](docs/backlog.md). La 1.0.0 livre le noyau et `senior-security`.

D'ici là, la v1 (daemon autonome compris) reste disponible au tag `senior-mode--v0.9.0` :

```
git clone --branch senior-mode--v0.9.0 https://github.com/Sycatle/senior-mode
claude --plugin-dir senior-mode/plugins/senior-mode
```

## Licence

MIT. Voir [LICENSE](LICENSE). Changements : [CHANGELOG.md](CHANGELOG.md).
