# TP3 — Réponses aux questions

## Mission 2.2 — Écarts révélés par `--check --diff` sur n2

La simulation (`ansible-playbook site.yml --check --diff`, voir `tp3-idempotence.txt`) compare l'état réel, posé à la main au TP1, avec l'état décrit par le rôle. Elle ne modifie rien. Sur **n2**, elle a trouvé ces écarts :

| Fichier / élément | Ligne(s) de différence |
|---|---|
| `/etc/nginx/sites-available/oreade` | `+# Fichier gere par Ansible - toute modification locale sera ecrasee` |
| `/etc/nginx/sites-available/oreade` | `+  add_header X-App-Version "1.0" always;` |
| `/var/www/oreade/index.html` | `+<p>Deploye par Ansible</p>` |
| paquets | `iputils-arping` absent (sera installé) |

La configuration nginx de n2 diffère donc de l'état de référence sur **deux lignes** : le commentaire d'en-tête et l'en-tête `X-App-Version`. Ce sont exactement les « deux lignes » dont parle le responsable d'exploitation. La même simulation montre que n1 avait les mêmes écarts : la bonne configuration est désormais celle du code, plus celle d'un nœud.

Récapitulatif de la simulation : n1 `changed=4`, n2 `changed=3`. La différence vient du handler `Recharger nginx` : il est simulé sur n1, qui porte le service, et sauté sur n2, où nginx est arrêté par le cluster.

Le module `apt` en mode `--check` exige `python3-apt`. Il a été installé à l'avance sur n1 et n2 avec le compte d'automatisation (étape `node` du script), donc l'erreur `python3-apt must be installed` n'est pas apparue.

## Mission 3.3 — `serial: 1`, `max_fail_percentage: 0` et `crm_resource --wait`

**Ce qu'apporte `serial: 1`.** Le play traite **un hôte à la fois**. Il enchaîne toute la séquence (standby → déploiement → unstandby → contrôle VIP) sur n1, puis seulement ensuite sur n2. Sans `serial`, Ansible exécute chaque tâche sur tous les hôtes en parallèle. Les deux `pcs node standby` partiraient ensemble : plus aucun nœud ne pourrait porter le groupe `oreade_web`, et le service serait coupé pendant toute la mise à jour. `serial: 1` garantit qu'un nœud reste en service. En revanche, il ne dit pas quoi faire si un nœud échoue.

**Ce qu'apporte `max_fail_percentage: 0`.** Dès qu'**un** hôte échoue dans un lot, tout le playbook s'arrête : il ne passe pas au lot suivant. Par défaut, Ansible retire seulement l'hôte en échec et continue avec les autres. Ici, on enchaînerait sur n2 alors que n1 est peut-être resté en standby ou cassé : le dernier nœud sain serait sorti du service. Ce paramètre n'organise pas le découpage en lots, il fixe seulement la tolérance aux échecs.

**Les deux ensemble.** `serial` découpe le déploiement en lots d'un nœud. `max_fail_percentage: 0` stoppe tout au premier lot en échec. Pris seul, aucun des deux ne suffit à garantir le « zéro coupure ».

**Sans `crm_resource --wait`.** `pcs node standby` rend la main dès que la demande est enregistrée, pas une fois les ressources déplacées. Sans attente, il se passerait deux choses :
- la tâche suivante (`systemctl is-active nginx`) pourrait encore voir nginx actif sur le nœud et faire échouer le play ;
- on pourrait toucher la configuration et recharger nginx sur un nœud qui sert encore le trafic.

Pareil après `unstandby` : sans attendre la stabilisation, Ansible passerait au nœud suivant et le mettrait en standby pendant que le cluster est encore en transition. On risquerait que les deux nœuds soient indisponibles en même temps, donc une coupure longue, voire des ressources arrêtées. `crm_resource --wait` bloque jusqu'à ce que le cluster n'ait plus aucune action en attente. C'est ce qui synchronise Ansible (qui configure) avec Pacemaker (qui décide où tourne le service).

**Résultat mesuré (`tp3-rolling.log`).** 132 sondes en 68 s : **0 erreur 5xx**, 122 réponses `200` et **10 sondes `000`** réparties en deux coupures d'environ 2,5 s. On compte une coupure par bascule :
- **11:50:55,6 → 11:50:58,2.** n1 passe en standby et le groupe bascule sur n2.
- **11:51:24,5 → 11:51:27,1.** n2 passe en standby et le groupe revient sur n1.

Il y a deux bascules et non une seule, parce que le groupe tournait sur n1, le premier nœud traité par `serial`. Après `unstandby` de n1, la stickiness (100) garde le groupe sur n2. La mise en standby de n2 le renvoie donc sur n1.

## Bonus — Secrets et dérive

**Le secret.** Le fichier `group_vars/cluster_vault.yml` commence par `$ANSIBLE_VAULT;1.1;AES256`. `git grep 'Oreade2026' $(git rev-list --all)` ne trouve rien dans tout l'historique. Le mot de passe du coffre est dans `~/.vault_pass` (droits 600), **hors du dépôt**. Il a remplacé la saisie interactive de `ansible-vault create`.

**Pourquoi `--check --diff` est le bon outil d'audit de conformité :**
- il compare l'état **réel** de chaque nœud à l'état **décrit et versionné** dans Git, qui sert de référence ;
- il le fait **sans rien modifier**, donc on peut le lancer en production ou chaque nuit dans une CI ;
- le `--diff` montre **la ligne exacte** qui a dérivé (ici `worker_connections 64` au lieu de `768`) et pas seulement « quelque chose a changé » ;
- le récapitulatif `changed=N` donne un indicateur chiffré de conformité : `changed=0` veut dire conforme.

**Sa limite : il ne voit que ce que le code décrit.**
- Une modification **hors du périmètre du rôle** reste invisible : un autre fichier dans `/etc/nginx/conf.d/`, un site ajouté dans `sites-enabled`, un paquet installé à la main, un compte créé, une règle de pare-feu.
- Il ne compare que les **lignes gérées**. `lineinfile` ne regarde que `worker_connections`, une autre directive changée dans `nginx.conf` passerait inaperçue.
- Les tâches `command`/`shell` sont sautées en mode check (par exemple `nginx -t`). Il ne vérifie donc pas que la configuration fonctionne vraiment, ni l'état **dynamique** : processus, ressources du cluster, contenu des données dans `/uploads/`.
- C'est une photo à un instant donné, pas une surveillance continue. C'est le rôle de la supervision (Zabbix, jour 4).
