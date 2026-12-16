# TP3 — Ansible pour l'automatisation des tâches d'administration (OréadeTrack)

**Module :** Architecture de systèmes répartis · BTC2 · Jour 3/5 · suite des [TP1](https://github.com/Ledbi/tp1-redondance-oreade) et [TP2](https://github.com/Ledbi/tp2-cluster-ha-oreade)

**Objectif.** Le TP a deux parties :
- transformer la configuration du service en code, sous la forme d'un dépôt Ansible idempotent ;
- déployer la version 1.1 d'OréadeTrack **sans coupure**, en faisant coopérer Ansible et le cluster Pacemaker du TP2.

## Architecture

| VM | Rôle | IP (host-only) |
|---|---|---|
| `adm` | Contrôleur Ansible : ansible-core 2.14.18, utilisateur `oreade`. Porte aussi la sonde `watch-vip.sh` | 192.168.56.10 |
| `n1` | Nœud géré, membre du cluster `oreade-ha`. Compte `ansible` avec sudo NOPASSWD | 192.168.56.11 |
| `n2` | Nœud géré, membre du cluster `oreade-ha`. Compte `ansible` avec sudo NOPASSWD | 192.168.56.12 |
| VIP | Ressource Pacemaker `oreade_vip` | 192.168.56.100 |

```
oreade-infra/
├── ansible.cfg                    inventaire, remote_user=ansible, become=sudo
├── inventory/hosts.yml            groupes web et cluster (n1, n2) + oreade_vip
├── group_vars/web.yml             oreade_app_version "1.1" (1.0 avant la mission 3)
├── group_vars/cluster_vault.yml   bonus, chiffré AES256 ; non publié, resté sur adm
├── roles/web/                     rôle idempotent :
│   ├── defaults/main.yml            - paquets, docroot, index.html.j2, oreade.conf.j2
│   ├── tasks/main.yml               - worker_connections, site activé
│   ├── handlers/main.yml            - nginx désactivé dans systemd, puis nginx -t
│   └── templates/                   - le handler ne recharge nginx que s'il tourne (nœud actif)
├── site.yml                       état de référence (service_facts + rôle web)
└── rolling-update.yml             serial: 1 + standby/unstandby Pacemaker + contrôle de la VIP
```

## Résultats

| Critère de réussite | Résultat |
|---|---|
| `ansible web -m ping` → `pong` sans mot de passe | ✅ sur n1 et n2 |
| 2ᵉ passage de `site.yml` → `changed=0` | ✅ au 2ᵉ et au 3ᵉ passage |
| `systemctl is-enabled nginx` reste `disabled` | ✅ |
| `curl -D- http://192.168.56.100/` → `X-App-Version: 1.1` | ✅ |
| Les deux nœuds servent la 1.1 | ✅ |
| `tp3-rolling.log` : 0 × 5xx, quelques `000` | ✅ **0 × 5xx** et 10 × `000`, soit 2 coupures de ~2,5 s (une par bascule) |
| `pcs status nodes` : aucun nœud en standby | ✅ `Online: n1 n2` |
| Au moins deux commits | ✅ 3 commits : `d272fad`, `3678b17`, `1ea202b` |
| Snapshot `fin-TP3` | ✅ sur adm, n1 et n2 |

## Livrables

| Livrable demandé | Fichier |
|---|---|
| 1. Arborescence de `~/oreade-infra` | [`oreade-infra/`](oreade-infra) |
| 2. `ansible-inventory --graph` et `ansible web -m ping` (+ setup et crm_node) | [`rendu/tp3-inventaire.txt`](rendu/tp3-inventaire.txt) |
| 3. `--check --diff` initial et récapitulatifs `changed=0` | [`rendu/tp3-idempotence.txt`](rendu/tp3-idempotence.txt), [`rendu/tp3-mission2.txt`](rendu/tp3-mission2.txt) |
| 4. Log du moniteur de VIP et comptages | [`rendu/tp3-rolling.log`](rendu/tp3-rolling.log), [`rendu/tp3-rolling-playbook.txt`](rendu/tp3-rolling-playbook.txt), [`rendu/tp3-etat-final.txt`](rendu/tp3-etat-final.txt) |
| 5. Réponses aux questions (2.2, 3.3 et bonus) | [`rendu/tp3-reponses.md`](rendu/tp3-reponses.md) |
| 6. `git log --oneline` | [`rendu/tp3-git-log.txt`](rendu/tp3-git-log.txt) |
| Bonus : Vault et dérive | [`rendu/tp3-bonus.txt`](rendu/tp3-bonus.txt) |
| Script utilisé pour dérouler le TP | [`scripts/tp3.sh`](scripts/tp3.sh) |

## Écarts par rapport à l'énoncé
- **Clé SSH déposée sans `ssh-copy-id`.** adm publie sa clé publique sur un serveur HTTP temporaire, et n1/n2 la copient dans `~ansible/.ssh/authorized_keys`. Le résultat est le même, sans mot de passe provisoire pour le compte `ansible`.
- **`openssh-server` manquant sur n1/n2.** Le premier essai a donné `Connection refused` : je l'ai installé avant la mission 1.
- **`python3-apt` installé à l'avance** sur n1/n2, parce que le mode `--check` en a besoin.
- **Vault.** J'ai utilisé `ansible-vault encrypt --vault-password-file ~/.vault_pass` au lieu de `ansible-vault create`, qui est interactif. Le fichier chiffré et son mot de passe sont restés sur adm.
- **Deux bascules au lieu d'une.** Au début de la mission 3, le groupe tournait sur n1. La mise à jour l'a donc fait passer de n1 à n2, puis de n2 à n1.

## Ce qu'il faut retenir
- **Ansible configure, Pacemaker décide.** Le rôle désactive nginx dans systemd et ne le recharge que là où il tourne. C'est le cluster qui le démarre.
- **L'idempotence se prouve.** Il faut `changed=0` au second passage, aucun horodatage dans les gabarits et `changed_when: false` sur les commandes de contrôle.
- **Un rolling update repose sur trois réglages :**
  - `serial: 1` pour traiter un nœud à la fois ;
  - `max_fail_percentage: 0` pour tout arrêter au premier échec ;
  - `crm_resource --wait` pour se synchroniser avec le cluster.
- **`--check --diff` détecte la dérive** sur ce que le code décrit, mais pas au-delà.

*TP réalisé avec l'aide de Claude (Anthropic).*
