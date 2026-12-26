# Orion — plateforme non-prod (Azure)

Infrastructure partagée par les applications non-prod d'Orion sur Azure : réseau, cluster
AKS, passerelle d'entrée, runner GitLab, monitoring ELK. Code Terraform, playbooks Ansible et
pipeline qui les applique.

| Dossier | Contenu | Appliqué par |
|---|---|---|
| `bootstrap/` | stockage des states Terraform (un par équipe), jamais détruit | à la main, en local |
| `foundation/` | ce qu'un pipeline ne peut pas créer lui-même : identités des pipelines, groupes, resource groups et droits, réseau et runner GitLab | à la main, en local |
| `platform/` | réseaux, cluster AKS, passerelle, VM ELK | pipeline de ce dépôt |
| `cluster-config/` | namespaces et droits dans le cluster | pipeline de ce dépôt |
| `modules/` | modules Terraform réutilisables (`key-vault`, `linux-vm`) | — |
| `ansible/` | configuration des VMs (runner, ELK) | runner : en local ; ELK : pipeline |

Dépôts voisins :
[`microcrm`](https://gitlab.com/younesyousfipro-group/orion/microcrm) (application, charts
Helm) et
[`microcrm-infra`](https://gitlab.com/younesyousfipro-group/orion/microcrm-infra)
(ressources Azure propres à MicroCRM).


## Pipeline

Tout changement de `platform/` passe par une merge request ; le pipeline l'applique avec sa
propre identité Azure, **sans aucun secret stocké dans GitLab**.

| Quand | Jobs | Accès à Azure |
|---|---|---|
| push sur une branche, merge request | `fmt` (mise en forme), `validate` (un job par dossier : `bootstrap`, `foundation`, `platform`, `modules/linux-vm`) | aucun : une branche ne lit jamais le state |
| merge dans `main` | les mêmes, puis `plan` (enregistre `tfplan`), puis `apply` **manuel** | identité `orion-np-infra-id`, par OIDC |

**Connexion à Azure (OIDC).** GitLab signe un jeton pour le job (« projet `platform-infra`,
branche `main` ») ; Azure le compare à la règle de confiance de `orion-np-infra-id` et laisse le
job agir sous cette identité le temps du job. Une autre branche ou un autre projet est refusé.
Seuls trois identifiants sont dans GitLab (*Settings* → *CI/CD* → *Variables*, *Protected* +
*Masked*) : `ARM_CLIENT_ID`, `ARM_TENANT_ID`, `ARM_SUBSCRIPTION_ID`.

**Appliquer un changement :**

1. démarrer le runner s'il est éteint : `az vm start -g orion-np-cicd-rg -n orion-np-runner-vm`
   (sinon les jobs restent en *pending*) ;
2. merge request verte, relue, fusionnée ;
3. pipeline de `main` : lire le log du job `plan` (ce qui sera ajouté, modifié, **détruit**) ;
4. lancer `apply` à la main : il applique ce fichier exact. Un plan périmé (state changé entre-temps)
   est refusé : relancer le pipeline.

`tfplan` contient des valeurs en clair : artefact réservé aux membres du projet (Developer et
plus), gardé un jour.

**Protections** : `main` n'accepte aucun push direct (*Allowed to push* : *No one*), seulement des
merge requests au pipeline vert. C'est ce qui fait la valeur d'OIDC : Azure fait confiance à tout
pipeline de `main`.

**En secours** (pipeline indisponible) : une personne du groupe `orion-np-platform-grp` peut lancer
`terraform plan` / `apply` dans `platform/` après `az login`, le même code sans changement. Son IP
doit être ouverte sur le pare-feu du storage des states.

`bootstrap/` et `foundation/` ne sont jamais appliqués par ce pipeline (ils créent son runner, son
identité et ses droits) : appliqués à la main, une fois ; le pipeline vérifie quand même leur code.


## Configurer le runner GitLab (Ansible, en local)

`ansible/runner.yml` installe Docker et GitLab Runner sur `orion-np-runner-vm` et l'inscrit comme
runner du groupe `orion` (executor Docker, tag `orion-np-runner`). Lancé en local, jamais par un
pipeline : redémarrer le runner tuerait le job qui le configure.

Prérequis sur le poste :

| Quoi | Pourquoi |
|---|---|
| ansible-core 2.22 (`pipx install ansible-core`) | dernière version, Python 3.13 à 3.15 sur le poste |
| un alias `orion-runner` dans `~/.ssh/config` (IP publique du runner, `azureuser`, clé dédiée) | l'inventaire ne contient que ce nom : ni IP ni clé dans le dépôt |
| le jeton du runner (`glrt-…`) dans le trousseau macOS, entrée `orion-runner-token` | le jeton n'est jamais écrit dans le dépôt |

Le runner se crée d'abord dans GitLab (groupe `orion` → *Build* → *Runners* → *Create group
runner*), qui affiche son jeton une seule fois. Puis, depuis `ansible/` :

```sh
security add-generic-password -a "$USER" -s orion-runner-token -w   # une fois : colle le jeton
ansible-lint runner.yml
GITLAB_RUNNER_TOKEN=$(security find-generic-password -s orion-runner-token -w) ansible-playbook runner.yml
```

Un second passage doit finir à `changed=0`. Jeton perdu : *Reset authentication token* sur la page du
runner, puis remplacer l'entrée du trousseau (même commande avec `-U`) et relancer le playbook.

**Réglages dans GitLab** (page du runner, groupe `orion` → *Build* → *Runners*) : tag
`orion-np-runner`, *Run untagged jobs* décoché (seuls les jobs qui demandent ce tag), *Protected*
décoché (les pipelines de merge request doivent pouvoir l'utiliser).

**Le runner ne fait jamais tourner de job root** : `privileged = false`, pas de socket Docker monté
dans les jobs. Cette VM porte les accès à l'infra ; les builds d'images, qui ont besoin d'un moteur
Docker root, tournent sur les runners partagés de GitLab. Un seul job à la fois (`concurrent = 1`,
2 vCPU).
