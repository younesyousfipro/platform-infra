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

