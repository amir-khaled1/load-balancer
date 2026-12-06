# Redondance du répartiteur de charge (Keepalived / VRRP)

Nginx est le seul point d'entrée du service : s'il tombe, tout le service tombe. Pour rendre le service hautement disponible (HA, High Availability), deux répartiteurs Nginx identiques se partagent une adresse IP virtuelle (VIP) avec VRRP, implémenté par Keepalived. lb1 porte la VIP et lb2 la reprend si lb1 tombe.

```
                 VIP 172.30.0.100 (portée par le MASTER)
                              │
  client .200, k6 .201 ───────┼──────── réseau 172.30.0.0/24
                              │
          ┌───────────────────┴───────────────────┐
   lb1 .11  Nginx + keepalived1           lb2 .12  Nginx + keepalived2
   MASTER, priorité 150                   BACKUP, priorité 100
          └───────────────────┬───────────────────┘
                     api × N (.128/25) ── postgres .10
```

## Plan d'adressage

| Élément | Adresse | Rôle |
| --- | --- | --- |
| Réseau | 172.30.0.0/24, passerelle .1 | Pont Docker du projet |
| postgres | 172.30.0.10 | Base de données |
| lb1 (nginx + keepalived1) | 172.30.0.11 | Répartiteur actif, priorité 150 |
| lb2 (nginx2 + keepalived2) | 172.30.0.12 | Répartiteur de secours, priorité 100 |
| VIP | 172.30.0.100 | Adresse utilisée par les clients |
| api | 172.30.0.128 à .254 | Adresses attribuées par Docker (`ip_range`) |
| client, k6 | 172.30.0.200, .201 | Outils de test |
| VRRP | VRID 51, 224.0.0.18, protocole IP 112 | Élection du MASTER |

## Fonctionnement

lb1 envoie une annonce VRRP par seconde. Si lb2 n'en reçoit plus pendant 3 × 1 s + (256 − 100) / 256 s, soit 3,61 s, il prend la VIP et envoie des ARP gratuits pour que les clients associent la VIP à sa MAC. Keepalived interroge aussi `/nginx_status` chaque seconde. Après 2 échecs, ou sur un `docker stop`, le nœud annonce une priorité 0 et lb2 prend la VIP aussitôt. Quand lb1 revient, il reprend la VIP, sauf avec `VRRP_PREEMPT=false`.

Choix de conception :

- Keepalived tourne en sidecar (`network_mode: service:nginx`), sans modifier l'image Nginx. lb2 est une copie de lb1 (`extends`), quel que soit l'algorithme de répartition.
- Le contrôle porte sur `/nginx_status`, servi par Nginx lui-même : une panne de backend ne déplace pas la VIP.
- Un contrôle en échec met le nœud en FAULT au lieu de baisser sa priorité. Un BACKUP ignore une annonce de priorité inférieure à la sienne (RFC 5798) et attendrait encore 3,6 s : sur Nginx figé, la bascule passe de 6,1 s à 2,5 s.
- Si le conteneur Nginx redémarre, le sidecar s'arrête et Docker le relance dans le nouvel espace réseau.

## Démarrage

(au root du projet)
```bash
docker compose down        # la première fois, pour recréer le réseau avec le plan d'adressage
docker compose --project-directory ha -f monolithe/docker-compose.yml -f ha/docker-compose.ha.yml up -d --build
docker compose --project-directory ha -f monolithe/docker-compose.yml -f ha/docker-compose.ha.yml exec client curl -si http://172.30.0.100/health
```

L'en-tête `X-LB` indique le répartiteur qui a répondu. Sous Docker Desktop, l'hôte ne peut pas joindre la VIP : les tests passent par les conteneurs `client` et `k6`. Pour éviter de répéter les `-f`, définir `COMPOSE_FILE="docker-compose.yml;docker-compose.ha.yml"` (séparateur `:` sous Linux et macOS).

Pour tester VRRPv3 avec des annonces toutes les 0,2 s :

```bash
VRRP_VERSION=3 VRRP_ADVERT_INT=0.2 docker compose -f docker-compose.yml -f docker-compose.ha.yml up -d keepalived1 keepalived2
```

## Tests de panne

```bash
ha/scripts/failover-test.sh graceful   # arrêt propre de keepalived1
ha/scripts/failover-test.sh crash      # docker kill sur lb1
ha/scripts/failover-test.sh hang       # docker pause sur lb1
```

Le script sonde la VIP toutes les 100 ms depuis le client, capture le trafic, injecte la panne puis remet lb1 en service. Les résultats vont dans `ha/captures/`, avec une ligne par essai dans `summary.csv`. Pour un essai sous charge, lancer k6 dans un autre terminal : `docker compose -f docker-compose.yml -f docker-compose.ha.yml run --rm -e SCENARIO=S1 k6`.

Coupure la plus longue vue par le client :

| Scénario | Docker Desktop, VRRPv2, 1 s | Banc Linux, VRRPv3, 0,2 s |
| --- | --- | --- |
| graceful | 0,77 s | aucune perte |
| crash | 3,56 à 4,16 s | 0,72 s |
| hang | 2,66 à 3,25 s | 1,94 s |

Dans le crash, lb2 devient MASTER 3,63 s après le `docker kill`. Le reste correspond à la requête de la sonde partie vers l'ancienne MAC. La colonne VRRPv3 reste à mesurer sur Docker.

## Wireshark

Avec le filtre `vrrp || arp` sur `ha/captures/<essai>.pcap`, on voit les annonces de lb1 (priorité 150), leur arrêt à la panne, puis l'annonce de lb2 et l'ARP gratuit qui associe 172.30.0.100 à sa MAC. Au retour de lb1, Wireshark signale « Duplicate IP address configured », ce qui correspond au changement de propriétaire de la VIP.

## Limites

- Les connexions ouvertes sur le répartiteur en panne sont perdues, car Nginx termine les connexions TCP et rien n'est synchronisé entre lb1 et lb2. L'état de l'algorithme repart aussi à zéro sur lb2.
- Les deux répartiteurs tournent sur le même hôte Docker, donc une panne de la machine n'est pas couverte.
- Si le multicast est bloqué, les deux nœuds prennent la VIP. `VRRP_UNICAST_PEER` passe alors VRRP en unicast.
- VRRP n'est pas authentifié, ce qui reste acceptable sur un réseau Docker isolé.
