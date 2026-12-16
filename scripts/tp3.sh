#!/bin/bash
# TP3 - Ansible. Usage : bash tp3.sh <etape>   (en root ; les commandes Ansible tournent en tant que oreade)
K=$(cd "$(dirname "$0")" && pwd); R=/root/tp3; mkdir -p $R
export ANSIBLE_NOCOLOR=1
O() { echo "oreade@adm:~/oreade-infra\$ $1"; runuser -l oreade -c "cd ~/oreade-infra 2>/dev/null; ANSIBLE_NOCOLOR=1 $1" 2>&1; echo; }
case $1 in
adm0)  # adm : compte oreade, Ansible, cle SSH, partage de la cle pour n1/n2 (mission 1.2)
  id oreade >/dev/null 2>&1 || useradd -m -s /bin/bash oreade
  chown -R oreade:oreade /home/oreade
  apt-get update -qq && DEBIAN_FRONTEND=noninteractive apt-get -y -qq install ansible git
  runuser -l oreade -c "test -f ~/.ssh/id_ed25519 || ssh-keygen -q -t ed25519 -N '' -C 'ansible@adm' -f ~/.ssh/id_ed25519"
  cp /home/oreade/.ssh/id_ed25519.pub $K/
  O "ansible --version | head -2" | tee $R/tp3-version.txt
  pkill -f http.server; sleep 1
  setsid nohup python3 -m http.server 8000 -d $K >/dev/null 2>&1 < /dev/null &
  sleep 1; echo "Cle publique servie : http://192.168.56.10:8000/id_ed25519.pub" ;;
node)  # n1 et n2 : compte d'automatisation (mission 1.1)
  id ansible >/dev/null 2>&1 || useradd -m -s /bin/bash ansible
  install -d -m 700 -o ansible -g ansible /home/ansible/.ssh
  curl -fsS http://192.168.56.10:8000/id_ed25519.pub > /home/ansible/.ssh/authorized_keys || { echo "ECHEC cle"; exit 1; }
  chown ansible:ansible /home/ansible/.ssh/authorized_keys; chmod 600 /home/ansible/.ssh/authorized_keys
  echo 'ansible ALL=(ALL) NOPASSWD: ALL' > /etc/sudoers.d/ansible
  chmod 440 /etc/sudoers.d/ansible
  visudo -c
  DEBIAN_FRONTEND=noninteractive apt-get -y -qq install python3-apt
  echo "== $(hostname) pret pour Ansible ==" ;;
m1)  # adm : depot, inventaire, premier contact (missions 1.2 fin, 1.3)
  { O "ssh -o StrictHostKeyChecking=accept-new ansible@n1 'sudo -n hostname'"
    O "ssh -o StrictHostKeyChecking=accept-new ansible@n2 'sudo -n hostname'"; } | tee $R/tp3-ssh.txt
  rm -rf /home/oreade/oreade-infra; cp -r $K/oreade-infra /home/oreade/; chown -R oreade:oreade /home/oreade/oreade-infra
  runuser -l oreade -c 'cd ~/oreade-infra && git init -q && git branch -M main && git config --global user.name "Oreade Ops" && git config --global user.email "ops@oreade.lab"'
  { O "ansible-inventory --graph"; O "ansible web -m ping"
    O "ansible web -m setup -a 'filter=ansible_default_ipv4'"; O "ansible cluster -a 'crm_node -l'"; } | tee $R/tp3-inventaire.txt ;;
m2)  # adm : simulation, application, idempotence, commit (mission 2)
  { echo "===== 1) SIMULATION AVANT APPLICATION ====="; O "ansible-playbook site.yml --check --diff"
    echo "===== 2) PREMIERE APPLICATION ====="; O "ansible-playbook site.yml"
    echo "===== 3) SECOND PASSAGE (idempotence) ====="; O "ansible-playbook site.yml"
    echo "===== 4) TROISIEME PASSAGE, recapitulatif ====="; O "ansible-playbook site.yml | tail -8"; } | tee $R/tp3-idempotence.txt
  { O "ansible cluster -a 'pcs status resources'"; O "ansible web -a 'systemctl is-enabled nginx'"
    O "curl -sD- -o /dev/null http://192.168.56.100/ | grep -i 'x-app-version\|x-served-by'"
    O "printf '*.retry\n*.log\n' > .gitignore; git add -A && git commit -qm 'Role web Oreade - etat de reference v1.0'; git log --oneline"; } | tee $R/tp3-mission2.txt ;;
m3)  # adm : rolling update 1.1 sous surveillance (mission 3)
  pkill -f watch-vip.sh; setsid nohup /home/oreade/watch-vip.sh > /tmp/tp3-rolling.log 2>&1 < /dev/null &
  sleep 5
  { O "sed -i 's/^oreade_app_version: .*/oreade_app_version: \"1.1\"/' group_vars/web.yml; grep version group_vars/web.yml"
    O "ansible-playbook rolling-update.yml"; } | tee $R/tp3-rolling-playbook.txt
  sleep 5; pkill -f watch-vip.sh
  { echo "===== COMPTAGES ====="
    echo "lignes en echec (000 ou 5xx) : $(grep -c ' 000\| 50[0-9]' /tmp/tp3-rolling.log)"
    echo "dont 5xx                     : $(grep -c ' 50[0-9]' /tmp/tp3-rolling.log)"
    echo "lignes 200                   : $(grep -c ' 200' /tmp/tp3-rolling.log)"
    echo "total                        : $(wc -l < /tmp/tp3-rolling.log)"
    echo "echecs :"; grep ' 000\| 50[0-9]' /tmp/tp3-rolling.log; } > $R/tp3-comptage.txt
  { cat /tmp/tp3-rolling.log; echo; cat $R/tp3-comptage.txt; } > $R/tp3-rolling.log
  cat $R/tp3-comptage.txt
  { O "curl -sD- -o /dev/null http://192.168.56.100/ | grep -i 'x-app-version\|x-served-by'"
    O "ansible web -a 'grep -o \"version 1\.[0-9]\" /var/www/oreade/index.html'"
    O "ansible cluster -a 'pcs status nodes'"; O "ansible cluster -a 'pcs constraint --full'"
    O "ansible web -a 'systemctl is-enabled nginx'"
    O "git add -A && git commit -qm 'OreadeTrack 1.1 - rolling update'; git log --oneline"; } | tee $R/tp3-etat-final.txt ;;
bonus)  # adm : secret chiffre + derive
  runuser -l oreade -c 'test -f ~/.vault_pass || { openssl rand -base64 18 > ~/.vault_pass; chmod 600 ~/.vault_pass; }'
  { O "printf \"hacluster_password: 'Oreade2026!'\n\" > group_vars/cluster_vault.yml; ansible-vault encrypt --vault-password-file ~/.vault_pass group_vars/cluster_vault.yml"
    O "head -1 group_vars/cluster_vault.yml"
    O "ansible cluster -m debug -a 'msg={{ hacluster_password }}' -e @group_vars/cluster_vault.yml --vault-password-file ~/.vault_pass"
    O "git add group_vars/cluster_vault.yml && git commit -qm 'Secret cluster chiffre'; git log --oneline"
    O "git grep -c 'Oreade2026' \$(git rev-list --all) || echo 'aucune occurrence en clair dans tout l historique Git'"
    echo "===== DERIVE ====="
    O "ansible n2 -a 'sed -i \"s/worker_connections 768/worker_connections 64/\" /etc/nginx/nginx.conf'"
    O "ansible-playbook site.yml --check --diff --limit n2"
    O "ansible-playbook site.yml --limit n2"
    O "ansible-playbook site.yml --check --diff --limit n2 | tail -4"; } | tee $R/tp3-bonus.txt ;;
out)  # adm : archive + historique + partage des livrables
  tar czf $R/tp3-oreade-infra.tgz --exclude=.git -C /home/oreade oreade-infra
  { O "git log --oneline"; O "find . -path ./.git -prune -o -type f -print | sort"; } | tee $R/tp3-git-log.txt
  pkill -f http.server; sleep 1
  setsid nohup python3 -m http.server 8000 -d $R >/dev/null 2>&1 < /dev/null &
  sleep 1; ls -l $R ;;
*) echo "etapes : adm0 (adm) | node (n1,n2) | m1 m2 m3 bonus out (adm)" ;;
esac
