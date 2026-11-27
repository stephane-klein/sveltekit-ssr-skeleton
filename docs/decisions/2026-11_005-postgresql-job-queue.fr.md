---
status: accepted
date: 2026-11-27
decision-makers: Stéphane Klein
ai-assistants: DeepSeek V4.1 Flash (OpenCode Go)
discussion: stephane-beads-e68
---

# ADR 005 — File d'attente de jobs et planificateur cron dans PostgreSQL

> Traduction française de
> [`2026-11_005-postgresql-job-queue.md`](./2026-11_005-postgresql-job-queue.md).
> En cas de divergence, la version anglaise fait foi.

## Contexte et problématique

Le skeleton SvelteKit SSR n'offre aujourd'hui aucun moyen d'exécuter une action
en dehors d'une requête HTTP. Je n'ai ni file d'attente, ni worker, ni tâche
planifiée. Une action lente, comme l'envoi d'un e-mail, l'exécution d'un import ou
le nettoyage de données, bloque la réponse HTTP ou reste une commande que je lance
à la main.

Je dois couvrir deux besoins :

- des jobs one-shot, déclenchés par une route ou par un script ;
- des actions récurrentes, décrites par une expression cron.

Je veux stocker la file d'attente dans PostgreSQL. C'est une contrainte de
cadrage, pas une option : le projet utilise déjà PostgreSQL directement, sans ORM,
et je ne veux pas ajouter Redis ni un autre service à exploiter.

Je veux que le worker puisse tourner de deux façons avec le même code métier :

- dans le process web lancé par `node build/index.js`, de façon optionnelle ;
- dans un container séparé.

Je veux que le process web puisse démarrer sans worker. Le mode in-process est
opt-in, c'est-à-dire activé explicitement ; le container séparé est le mode
classique.

Je veux que le cron reste correct quand deux workers tournent. Quand je tue un
worker au milieu d'un job, je veux que le comportement soit documenté : reprise,
perte ou rejeu. Je veux que les handlers sachent ce que cela implique.

## Critères de décision

Voici les critères qui m'ont guidé vers ce choix :

- Aucun service externe supplémentaire : je veux que la file d'attente et le
  worker utilisent PostgreSQL. Le worker est un processus de l'application, pas un
  service tiers à exploiter.
- Si possible, une seule librairie de base de données : le pool `postgres` existant,
  avec `pg-metrics`, `waitForDb` et `sql.end`.
- Si possible, un seul système de migration et un seul schéma consolidé :
  `postgres-shift`, `sqls/migrations/` et `sqls/schema.sql`.
- Le worker tourne dans le process web ou dans un container séparé avec le même
  code. Le process web démarre sans worker par défaut.
- Une intégration facile dans le projet, sans gros refactoring.

## Options envisagées

J'ai envisagé trois options :

- **A. [pg-boss](https://github.com/timgit/pg-boss) 12.40.0** — une librairie
  de file d'attente PostgreSQL complète.
- **B. [graphile-worker](https://github.com/graphile/worker) 0.18.0** — une
  librairie de file d'attente PostgreSQL avec une API de jobs SQL-first.
- **C. Une table `jobs` et une table `scheduled_tasks`, avec
  [croner](https://github.com/Hexagon/croner) 11.0.1** — la file d'attente est
  écrite dans le SQL du projet.

J'ai relevé les faits ci-dessous le 27 novembre 2026 sur npm et l'API GitHub.

| Option                                                   | Version       | Licence               | Modèle économique                                                 | Stockage de la file                                        | Verrouillage                                                      | Cron                          | Maintenance                                                 |
| :------------------------------------------------------- | :------------ | :-------------------- | :---------------------------------------------------------------- | :--------------------------------------------------------- | :---------------------------------------------------------------- | :---------------------------- | :---------------------------------------------------------- |
| A. [pg-boss](https://github.com/timgit/pg-boss)          | 12.40.0       | MIT                   | Community : un mainteneur, des sponsors, pas d'édition payante    | schéma `pgboss`, possédé par la librairie                  | `FOR UPDATE SKIP LOCKED`                                          | cron et RRULE                 | 4 167 étoiles, 11 issues ouvertes, push le 27 novembre 2026 |
| B. [graphile-worker](https://github.com/graphile/worker) | 0.18.0        | MIT (cœur)            | Open Core : Worker Pro est propriétaire, de 25 à 100 USD par mois | schéma `graphile_worker`, tables privées et une vue `jobs` | `FOR UPDATE SKIP LOCKED`                                          | crontab avec `known_crontabs` | 2 455 étoiles, 47 issues ouvertes, push le 25 novembre 2026 |
| C. Maison + [croner](https://github.com/Hexagon/croner)  | croner 11.0.1 | Code du projet et MIT | —                                                                 | `jobs` et `scheduled_tasks`                                | `FOR UPDATE SKIP LOCKED` et un compare-and-swap sur `next_run_at` | croner calcule `next_run_at`  | Le projet possède le code                                   |

J'ai évalué séparément les librairies de planification. Aucune ne persiste une
file d'attente : elles peuvent seulement évaluer ou déclencher des expressions
cron.

| Librairie                                   | Version | Persistance | Ce qu'elle peut faire ici                              |
| :------------------------------------------ | :------ | :---------- | :----------------------------------------------------- |
| [croner](https://github.com/Hexagon/croner) | 11.0.1  | aucune      | calculer `next_run_at` ; retenue pour l'option C       |
| cron-schedule                               | 8.0.1   | aucune      | calculer des planifications ; non retenue              |
| node-cron                                   | 4.6.0   | aucune      | déclencher en mémoire ; non retenue                    |
| node-schedule                               | 2.1.2   | aucune      | déclencher en mémoire ; non retenue                    |
| toad-scheduler                              | 4.2.0   | aucune      | déclencher en mémoire ; dépend de croner ; non retenue |
| bree                                        | 9.2.9   | aucune      | worker threads et cron en mémoire ; non retenue        |
| cron                                        | 4.4.2   | aucune      | analyse et déclenchement en mémoire ; non retenue      |

croner est la correspondance la plus proche du planificateur minimaliste que
j'ai repéré dans le spike : zéro dépendance, licence MIT, `nextRun()` et
`nextRuns()`, gestion des fuseaux horaires, expressions à 5, 6 ou 7 champs et
protection contre les chevauchements. Je la retiens dans l'option C pour calculer
la prochaine occurrence ; elle ne porte pas la file d'attente.

## Décision retenue

Option retenue : **C**. Une table `jobs` et une table `scheduled_tasks`, avec
croner pour l'évaluation du cron.

J'ai pris cette décision avec beaucoup d'hésitation. pg-boss et ma solution
maison satisfaisaient tous les deux mes exigences. pg-boss est une librairie
complète, sous licence MIT, et le second pool `pg` et l'absence de métriques
applicatives pour ses requêtes n'étaient pas des obstacles. Ce choix n'est pas un
verdict contre pg-boss.

### Stocker la file d'attente dans PostgreSQL

La file d'attente est une paire de tables dans le schéma applicatif. Le code
serveur enregistre un job dans PostgreSQL, et un worker le prend pour exécuter son
handler. La base est la seule interface.

### Écrire la file d'attente dans le SQL du projet

La file d'attente est du SQL que je possède : le schéma, les états et les
fonctions restent dans `sqls/schema.sql` et `sqls/functions.sql`.

### Calculer le cron avec croner

croner ne stocke rien : c'est un calculateur d'occurrences, pas une file
d'attente. La ligne de `scheduled_tasks` reste l'état durable, et croner calcule
`next_run_at` à partir de l'expression cron, du fuseau horaire et de l'occurrence
précédente. Une planification due pendant qu'aucun worker ne tourne est rattrapée
une fois.

### Lancer le worker dans un container séparé

Le worker tourne dans un container séparé par défaut. Le process web démarre un
worker seulement avec `MY_APP_WORKER_MODE=in-process`, et le même code worker sert
dans les deux cas.

### Rejouer un job interrompu

Quand je tue un worker au milieu d'un job, le job reste `running` dans PostgreSQL.
Après le timeout du verrou, le worker suivant le remet en attente et le rejoue.
Un job peut donc s'exécuter plus d'une fois après un crash, et les handlers
doivent être idempotents.

### Estimation de l'implémentation

| Élément                   | Estimation                     |
| :------------------------ | :----------------------------- |
| Tables SQL                | 2 (`jobs`, `scheduled_tasks`)  |
| Fonctions SQL             | 9, dont la fonction du trigger |
| Lignes de code SQL        | environ 340                    |
| Lignes de code JavaScript | environ 450                    |

Je considère qu'elle reste modeste.

J'ai documenté les détails d'implémentation (le schéma, les fonctions SQL, etc.)
dans [`docs/agents/jobs.md`](../agents/jobs.md).

### Points forts et points faibles de la solution retenue

La solution retenue est **C. Une table `jobs` et une table `scheduled_tasks`,
avec croner**. Je la reprends avec quatre des cinq critères de la section
« Critères de décision ». J'ajoute une objection qui ne dépend d'aucun critère : la
réimplémentation maison.

**Aucun service externe supplémentaire**

- Point fort : la file d'attente et le worker utilisent PostgreSQL. Je n'ajoute ni
  Redis ni un autre service à exploiter.

**Une seule librairie de base de données**

- Point fort : j'utilise le pool `postgres` existant, avec son intégration
  `pg-metrics`, `waitForDb` et `sql.end`. Il n'y a pas de second pool ni
  d'adaptateur `db` maison.

**Un seul système de migration et un seul schéma consolidé**

- Point fort : `postgres-shift`, `sqls/migrations/` et `sqls/schema.sql` gèrent
  aussi la file d'attente. Je n'ai pas besoin d'ajouter un second système de
  migration.

**Le worker dans le process web ou dans un container séparé**

- Point fort : le même code worker tourne dans les deux modes, et le process web
  démarre sans worker par défaut.

**Réimplémenter une file d'attente**

- Point faible : le problème est résolu depuis longtemps par des librairies
  matures, et une implémentation maison ajoute du code à maintenir. Cependant,
  avec OpenCode et les agents IA de coding de 2026, je peux implémenter la file
  d'attente exactement selon les besoins du projet, et rapidement.
- Point fort : je peux adapter la file d'attente aux besoins et à la doctrine
  exacts du projet, sans fonctionnalité dont je n'ai pas besoin.
- Point fort : je n'ai pas besoin de gérer d'éventuels breaking changes lors de
  montées de version d'une librairie sur laquelle je me serais basé.

## Avantages et inconvénients des autres options

Ce qui suit n'est pas un classement. C'est ce que je retiens de chaque option,
avec ce qui me convainc et ce qui me gêne. pg-boss était un concurrent sérieux. Si
la file d'attente grandit, ou si sa maintenance devient une charge, il reste ma
solution de migration.

### A. [pg-boss](https://github.com/timgit/pg-boss) 12.40.0

**Points forts**

- Je profite des relances, de la planification cron et RRULE, des heartbeats, des
  clés de singleton, des dead letters et de la supervision multi-instance.
- La librairie est sous licence MIT et activement maintenue : 4 167 étoiles,
  11 issues ouvertes, un push le 27 novembre 2026.
- Elle n'a pas d'édition payante.
- Elle propose aussi un dashboard web tout prêt, mais il faut l'instancier à côté
  du projet, sur un virtualhost dédié.
- Je peux insérer des jobs depuis SQL : `pgboss.create_queue('name', '{}'::jsonb)`
  puis `INSERT INTO pgboss.job (name, data)`. Cela fonctionne aussi depuis un
  trigger.

**Points faibles**

- Le schéma `pgboss` et ses migrations appartiennent à la librairie (version de
  schéma 48). Je ne peux pas les mettre dans `sqls/schema.sql`, et
  `postgres-shift` ne les gère pas.
- La librairie exige `pg` ; si je veux utiliser le pool `postgres` existant, je
  dois écrire un adaptateur `db` maison. L'adaptateur doit renvoyer chaque jeu de
  résultats d'une requête multi-instructions, comme le fait `pg`.
- Un INSERT SQL direct n'émet pas la notification LISTEN/NOTIFY que `send()` émet ;
  le worker prend le job au prochain poll. Le chemin de mise en file SQL utilise
  une table interne, pas une API SQL stable.

### B. [graphile-worker](https://github.com/graphile/worker) 0.18.0

**Points forts**

- La librairie propose une API de jobs SQL-first : `graphile_worker.add_job()` et une vue
  `jobs`. Cela correspond à mon approche SQL brut.
- La librairie fournit le cron, les clés de job, les relances avec backoff
  exponentiel et une vue `jobs` pour le statut.
- Le cœur est sous licence MIT et activement maintenu : 2 455 étoiles, 47 issues
  ouvertes, un push le 25 novembre 2026.

**Points faibles**

- Quand je tue un worker, ses jobs restent verrouillés quatre heures par défaut.
  La récupération configurable est Worker Pro, un preset propriétaire de 25 à 100
  USD par mois. Pour ce projet, c'est le modèle open core qui élimine l'option :
  je ne veux pas de projet open core ici.
- Le schéma et les migrations appartiennent à la librairie.
- La librairie exige `pg`.

## Informations complémentaires

- [pg-boss](https://github.com/timgit/pg-boss) — version 12.40.0, MIT.
- [table des jobs SQL de pg-boss](https://pgboss.io/sql/job-table) — inserts SQL
  directs.
- [graphile-worker](https://github.com/graphile/worker) — version 0.18.0, cœur
  MIT.
- [Graphile Worker Pro](https://worker.graphile.org/docs/pro) — preset
  propriétaire.
- [croner](https://github.com/Hexagon/croner) — version 11.0.1, MIT.
- `stephane-beads-e68` — le spike qui a produit cet ADR.
