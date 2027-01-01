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

Tout changement de `platform/`, de `cluster-config/` ou de la VM ELK passe par une merge request ; le pipeline l'applique
avec sa propre identité Azure, **sans aucun secret stocké dans GitLab**.

| Quand | Jobs | Accès à Azure |
|---|---|---|
| push sur une branche, merge request | `fmt` (mise en forme), `validate` (un job par dossier : `bootstrap`, `foundation`, `platform`, `cluster-config`, `modules/key-vault`, `modules/linux-vm`), `ansible-lint` (playbooks) | aucun : une branche ne lit jamais le state |
| merge dans `main` | les mêmes, puis les jobs ci-dessous | identité `orion-np-infra-id`, par OIDC |

```
plan-platform ─► apply-platform (manuel) ─┬─► configure-elk
                                          └─► plan-cluster-config ─► apply-cluster-config (manuel)
```

**Connexion à Azure (OIDC).** GitLab signe un jeton pour le job (« projet `platform-infra`,
branche `main` ») ; Azure le compare à la règle de confiance de `orion-np-infra-id` et laisse le
job agir sous cette identité le temps du job. Une autre branche ou un autre projet est refusé.
Seuls trois identifiants sont dans GitLab (*Settings* → *CI/CD* → *Variables*, *Protected* +
*Masked*) : `ARM_CLIENT_ID`, `ARM_TENANT_ID`, `ARM_SUBSCRIPTION_ID`.

**Appliquer un changement :**

1. démarrer ce qui est éteint :
   - runner, sinon les jobs restent en *pending* : `az vm start -g orion-np-cicd-rg -n orion-np-runner-vm`
   - ELK, sinon `configure-elk` échoue (*unreachable*) : `az vm start -g orion-np-monitoring-rg -n orion-np-elk-vm`
   - cluster, sinon `plan-cluster-config` échoue : `az aks start -g orion-np-aks-rg -n orion-np-aks` ;
2. merge request verte, relue, fusionnée ;
3. pipeline de `main` : lire le log de `plan-platform` (ce qui sera ajouté, modifié, **détruit**) ;
4. lancer `apply-platform` à la main : il applique ce fichier exact. Un plan périmé (state changé
   entre-temps) est refusé : relancer le pipeline ;
5. `configure-elk` et `plan-cluster-config` démarrent seuls ; lire ce second plan, puis lancer
   `apply-cluster-config`. Machine oubliée : la démarrer, puis relancer le job rouge.

Les fichiers `tfplan` contiennent des valeurs en clair : artefacts réservés aux membres du projet (Developer et
plus), gardés un jour.

**Protections** : `main` n'accepte aucun push direct (*Allowed to push* : *No one*), seulement des
merge requests au pipeline vert. C'est ce qui fait la valeur d'OIDC : Azure fait confiance à tout
pipeline de `main`.

**En secours** (pipeline indisponible) : une personne du groupe `orion-np-platform-grp` peut lancer
`terraform plan` / `apply` dans `platform/` après `az login`, le même code sans changement. Son IP
doit être ouverte sur le pare-feu du storage des states.

`bootstrap/` et `foundation/` ne sont jamais appliqués par ce pipeline (ils créent son runner, son
identité et ses droits) : appliqués à la main, une fois ; le pipeline vérifie quand même leur code.


## Gateway : adresses et routes (`platform/appgw.tf`)

Une seule adresse publique, `orion-np.francecentral.cloudapp.azure.com`. Le port donne l'environnement, puis le chemin
donne l'application : `/api` va au back, le reste au front.

| Environnement | Port | Front | Back |
|---|---|---|---|
| `staging` | 443 | `10.10.0.210` | `10.10.0.211` |
| `dev` | 8443 | `10.10.0.200` | `10.10.0.201` |

- **HTTPS partout** : le port 80 renvoie vers le 443. Il doit rester ouvert, Let's Encrypt l'appelle pour renouveler le certificat.
- **Certificat** : lu dans le coffre de MicroCRM (`microcrm-tls`). Après un renouvellement, la gateway prend le nouveau seule, en 4 heures au plus.
- Ces adresses privées sont choisies dans `microcrm` (`helm/microcrm/values-<environnement>.yaml`) : à changer des deux côtés.
- **Demander une route** : merge request sur ce fichier, relue et appliquée par l'équipe plateforme.
- **Réponse 502** : la gateway fonctionne, mais ne joint pas l'application. Regarder *Backend health* dans le portail.


## Modules partagés (`modules/`)

Les autres dépôts appellent un module par un **tag Git** : ils gardent leur version tant qu'ils ne
changent pas le tag, même si le module évolue ici. `platform/` et `foundation/` l'appellent par son
chemin (`../modules/…`), donc toujours dans sa dernière version.

```hcl
source = "git::https://gitlab.com/younesyousfipro-group/orion/platform-infra.git//modules/key-vault?ref=modules-v1.1.0"
```

**Publier une version**, une fois le module fusionné dans `main` : `git tag -a modules-vX.Y.Z -m "…"`,
puis `git push origin modules-vX.Y.Z`. Un tag publié ne se déplace jamais : une correction = un
nouveau tag.


## Namespaces et droits (`cluster-config/`)

Chaque application reçoit un namespace par environnement, avec les droits dessus. Son pipeline et son
équipe y déploient, et ne peuvent rien faire dans le reste du cluster.

| Namespace | CPU réservable | Mémoire réservable | Qui y déploie (rôle *AKS RBAC Writer*) |
|---|---|---|---|
| `microcrm-dev` | 1 | 2 Gi | `microcrm-np-deploy-id` (pipeline `microcrm`), `microcrm-np-devops-grp` (dépannage ponctuel) |
| `microcrm-staging` | 1,5 | 3 Gi | les mêmes |

- **Ajouter un namespace** : une ligne dans `cluster-config/namespaces.tf`, avec son quota, puis une ligne par droit dans
  `cluster-config/rights.tf`, merge request.
- **En retirer un supprime tout ce qui tourne dedans.**
- **Quota** : la somme des `requests` des pods. Il empêche `dev` de prendre la place de `staging` sur le nœud qu'ils partagent.
  Un pod sans `requests` est refusé, même lancé à la main (`kubectl run`).
- Chaque namespace n'accepte que des pods sans root ni droit particulier (*Pod Security* `restricted`).
- Si `foundation/` est recréé, remplacer les deux identifiants de `cluster-config/rights.tf` et celui de
  `platform/network.tf` (commandes dans les fichiers).

**Essayer un changement avant de le pousser** (sans l'appliquer), avec le tunnel et les prérequis de
« Se connecter au cluster » :

```sh
cd cluster-config
export AAD_LOGIN_METHOD=azurecli                # se connecter avec la session az login
export KUBE_PROXY_URL=socks5://localhost:1080   # joindre le cluster par le tunnel
terraform init
terraform plan
```


## Configurer le runner GitLab (Ansible, en local)

`ansible/runner.yml` installe Docker et GitLab Runner sur `orion-np-runner-vm` et l'inscrit comme
runner du groupe `orion` (executor Docker, tag `orion-np-runner`). Lancé en local, jamais par un
pipeline : redémarrer le runner tuerait le job qui le configure.

Prérequis sur le poste :

| Quoi | Pourquoi |
|---|---|
| ansible-core 2.22 (`pipx install ansible-core`) | dernière version, Python 3.13 à 3.15 sur le poste |
| un alias `orion-runner` dans `~/.ssh/config` (IP publique du runner, `azureuser`, clé dédiée) | pour le runner, l'inventaire ne contient que ce nom : son IP publique et sa clé restent sur le poste |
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


## Configurer la VM ELK (Ansible, par le pipeline)

`ansible/elk.yml` décrit la VM `orion-np-elk-vm`. Le job `configure-elk` le lance après chaque `apply` :
il lit la clé SSH dans le coffre `orion-np-elk-kv-7njx`, avec l'identité du pipeline. **Aucune clé dans
GitLab**, et la copie du job disparaît avec lui.

| Fichier | Contenu |
|---|---|
| `ansible/elk.yml` | ce qui doit être en place sur la VM |
| `ansible/inventory.ini` | son adresse privée |
| `ansible/known_hosts` | son identité SSH (clé publique) : le job refuse toute autre machine |

**Si la VM est recréée**, son identité change et `configure-elk` échoue (*host key verification failed*).
Relever la nouvelle clé par Azure (commande en tête de `known_hosts`), remplacer la ligne, merge request.


## Se connecter à la VM ELK (SSH)

La VM n'accepte SSH que depuis le runner, et sa clé est dans un coffre fermé à Internet : le runner
sert de passage pour les deux.

```
poste ── tunnel par le runner ──► coffre ELK  (lire la clé)
poste ── rebond par le runner ──► VM ELK      (se connecter)
```

Prérequis : l'alias `orion-runner` (section sur le runner) et une session `az login` d'un membre de
`orion-np-platform-grp`.

**Une seule fois**, dans `~/.ssh/config` :

```
Host orion-elk 10.13.0.4
    HostName 10.13.0.4
    User azureuser
    ProxyJump orion-runner
    IdentityFile ~/.ssh/orion-elk
    IdentitiesOnly yes
```

**Ensuite, à chaque fois :**

```sh
ssh -D 1080 -N orion-runner           # terminal 1 : le tunnel, à laisser ouvert (n'affiche rien)

HTTPS_PROXY=socks5h://localhost:1080 az keyvault secret download \
  --vault-name orion-np-elk-kv-7njx --name elk-ssh-private-key --file ~/.ssh/orion-elk   # terminal 2
chmod 600 ~/.ssh/orion-elk
ssh orion-elk

# à la fin : la clé ne reste que dans le coffre
ssh-add -d ~/.ssh/orion-elk           # l'agent SSH peut l'avoir gardée en mémoire
rm ~/.ssh/orion-elk
```

Tant que la clé est sur le poste, `elk.yml` peut être essayé avant d'être poussé. Il a besoin des trois
mots de passe d'ELK et de la clé de Kibana, lus dans le même coffre :

```sh
cd ansible
export HTTPS_PROXY=socks5h://localhost:1080
export ELASTIC_PASSWORD=$(az keyvault secret show --vault-name orion-np-elk-kv-7njx --name elk-elastic-password --query value -o tsv)
export KIBANA_SYSTEM_PASSWORD=$(az keyvault secret show --vault-name orion-np-elk-kv-7njx --name elk-kibana-system-password --query value -o tsv)
export LOGSTASH_PASSWORD=$(az keyvault secret show --vault-name orion-np-elk-kv-7njx --name elk-logstash-password --query value -o tsv)
export KIBANA_ENCRYPTION_KEY=$(az keyvault secret show --vault-name orion-np-elk-kv-7njx --name elk-kibana-encryption-key --query value -o tsv)
unset HTTPS_PROXY

ansible-playbook elk.yml   # deux fois : la seconde doit afficher changed=0
```


## Les logs de MicroCRM (ELK)

```
nœud AKS : /var/log/pods/microcrm-* ─► Filebeat ─► VM ELK : Logstash ─► Elasticsearch ◄─ Kibana
```

| Brique | Rôle | Où elle est décrite |
|---|---|---|
| Filebeat | lit les logs des pods et les envoie ; un par nœud, namespace `logging` | `cluster-config/filebeat.tf` |
| Logstash | jette les contrôles de santé de Kubernetes, range à part ceux de la gateway, donne les mêmes champs au front et au back | `ansible/files/logstash/20-filter.conf` |
| Elasticsearch | range les logs, un flux par environnement (`logs-microcrm-dev`, `logs-microcrm-staging`), un autre pour les contrôles de santé de la gateway (`logs-microcrm.health-*`), 30 jours | `ansible/files/elasticsearch.yml`, `ansible/elk.yml` |
| Kibana | affiche les logs et trois dashboards, surveille avec trois alertes | `ansible/templates/kibana.yml.j2`, `ansible/files/kibana/` |

**Ouvrir Kibana**, qui n'est pas publié sur Internet :

```sh
ssh -L 5601:10.13.0.4:5601 -N orion-runner   # à laisser ouvert
```

Puis `http://localhost:5601`, compte `elastic`, mot de passe `elk-elastic-password` du coffre.

**Les dashboards** (menu *Dashboards*) :

| Dashboard | Ce qu'il montre | Fichier |
|---|---|---|
| *MicroCRM - Performance* | `staging` : disponibilité du back, temps de réponse, erreurs | `ansible/files/kibana/dashboard-performance.json` |
| *MicroCRM - Security* | `dev` et `staging` : visiteurs, robots, pages inconnues demandées | `ansible/files/kibana/dashboard-security.json` |
| *MicroCRM - Delivery (DORA)* | `staging` : rythme et fiabilité des livraisons. En erreur tant que personne n'a collé les données de `scripts/dora.py` (dépôt `microcrm`) | `ansible/files/kibana/dashboard-dora.json` |

Le job `configure-elk` les remplace à chaque passage : une retouche faite dans Kibana est perdue si elle n'est pas reportée dans
le fichier. Un diagramme en bâtons n'affiche une tranche de temps qu'une fois finie (5 minutes sur une période de 3 heures) :
pour suivre un test en direct, choisir *Last 15 minutes*.

**Les alertes** (menu *Stack Management* → *Alerts*), sur `staging` seulement, vérifiées chaque minute :

| Alerte | Se déclenche quand | Fichier |
|---|---|---|
| disponibilité | la gateway n'a reçu aucune bonne réponse du front ou du back depuis 5 minutes | `ansible/files/kibana/alert-availability.json` |
| performance | sur 5 minutes et au moins 50 requêtes, 95 % des requêtes ne passent plus sous 500 ms | `ansible/files/kibana/alert-performance.json` |
| sécurité | une adresse demande 5 pages inconnues ou plus en 10 minutes | `ansible/files/kibana/alert-security.json` |

Elles se voient dans Kibana seulement : l'envoi par email demande une licence payante. L'alerte de disponibilité se déclenche aussi
quand le cluster ou la gateway est éteint exprès.

**Changer les mots de passe** : ajouter 1 à `elk_password_version` dans `platform/elk.tf`, merge request, `apply-platform`.
Le job `configure-elk` les met ensuite en place.

**Essayer le filtre de Logstash** sans Filebeat, avec les lignes de `ansible/tests/` (10 lignes, dont 2 contrôles de santé
de Kubernetes à jeter et 2 de la gateway à ranger à part), après un `ansible-playbook elk.yml` :

```sh
scp -r ansible/tests orion-elk:/tmp/logstash-test
ssh orion-elk '
  sudo cp /etc/logstash/conf.d/20-filter.conf /etc/logstash/conf.d/30-output.conf /tmp/logstash-test/
  sudo chown -R logstash /tmp/logstash-test
  sudo -u logstash /usr/share/logstash/bin/logstash --path.settings /etc/logstash \
    --path.data /tmp/logstash-test/data -f "/tmp/logstash-test/*.conf" < /tmp/logstash-test/logstash-lines.json
  sudo rm -rf /tmp/logstash-test'
```

Résultat dans Kibana, *Dev Tools* : `GET logs-microcrm-test/_search` renvoie 6 lignes, `GET logs-microcrm.health-test/_search`
en renvoie 2. Les effacer ensuite : `DELETE _data_stream/logs-microcrm-test`, puis `DELETE _data_stream/logs-microcrm.health-test`.


## Se connecter au cluster (`kubectl`)

Le cluster `orion-np-aks` n'est pas joignable depuis Internet et n'a aucun compte local. Il faut
passer deux contrôles : le **réseau** (tunnel SSH par le runner, seule machine autorisée à
joindre l'API) et l'**identité** (Entra ID, membre de `orion-np-platform-grp`).

```
poste (kubectl) ══ tunnel SSH ══► runner ──► API du cluster (adresse privée, port 443)
```

Prérequis sur le poste :

| Quoi | Pourquoi |
|---|---|
| l'alias SSH `orion-runner` (section précédente), depuis l'IP d'administration autorisée | ouvrir le tunnel |
| une session `az login` d'un membre du groupe | obtenir un jeton Entra ID |
| `kubectl`, à une version mineure d'écart au plus avec le cluster (1.36) | écart maximal pris en charge par Kubernetes |
| `kubelogin` de Microsoft (`brew install Azure/kubelogin/kubelogin`, nom complet : un autre projet porte le même) | donner ce jeton à `kubectl` |

**Une seule fois**, enregistrer le cluster dans un fichier à part (il ne contient aucun secret) :

```sh
export KUBECONFIG=~/.kube/orion-np
az aks get-credentials -g orion-np-aks-rg -n orion-np-aks -f ~/.kube/orion-np
kubelogin convert-kubeconfig -l azurecli                                      # jeton de la session az login
kubectl config set-cluster orion-np-aks --proxy-url=socks5://localhost:1080   # passer par le tunnel
```

**Ensuite, à chaque fois :**

```sh
ssh -D 1080 -N orion-runner           # terminal 1 : le tunnel, à laisser ouvert (n'affiche rien)

export KUBECONFIG=~/.kube/orion-np    # terminal 2
kubectl get nodes
```

| Erreur | Cause probable |
|---|---|
| `connection refused` sur le port 1080 | le tunnel est fermé |
| `Forbidden` | connecté, mais sans droit : vérifier le groupe |
| délai dépassé | cluster arrêté (`az aks start -g orion-np-aks-rg -n orion-np-aks`) ou réseau |

`az` et `kubectl` ne s'installent pas sur le runner : il exécute le code des pipelines, une session
d'administrateur n'a rien à y faire.
