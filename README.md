# RabbitMQ on Azure Kubernetes Service (AKS)

Deploy a highly available **RabbitMQ 3.13** cluster on a **private AKS cluster** using the official [RabbitMQ Cluster Operator](https://github.com/rabbitmq/cluster-operator), with classic mirrored queues, zone-redundant storage, and an internal Azure Load Balancer.

## Contents

| File | Description |
| --- | --- |
| [01-RabbitMQAKS-AddNode.sh](01-RabbitMQAKS-AddNode.sh) | Bash script that adds a dedicated AKS node pool for RabbitMQ, installs the Cluster Operator, deploys the cluster, and validates it. |
| [02-rabbitmq-classic-mirrored.yaml](02-rabbitmq-classic-mirrored.yaml) | Kubernetes manifest: namespace, admin secret, load-definitions secret (users/vhosts/`ha-all` mirroring policy), `RabbitmqCluster` CR, and PodDisruptionBudget. |

## Architecture

- **AKS node pool** `rmqnp` — 3 nodes, `Standard_D4s_v5`, spread across zones 1/2/3, tainted `workload=rabbitmq:NoSchedule`.
- **RabbitMQ cluster** — 3 replicas, pinned to the dedicated pool via `nodeSelector` + tolerations.
- **High availability** — pod anti-affinity (one pod per node) + `topologySpreadConstraints` (one pod per zone) + PDB (`maxUnavailable: 1`).
- **Storage** — 256 GiB per pod on `managed-csi-premium` (Premium SSD, zone-redundant via node placement).
- **Networking** — internal Azure Load Balancer (`azure-load-balancer-internal: "true"`) exposing AMQP (5672) and management UI (15672).
- **Mirroring** — `ha-all` policy applied to all classic queues (`ha-mode: all`, `ha-sync-mode: automatic`).
- **Partition handling** — `pause_minority`.

## Prerequisites

- Azure CLI, `kubectl`, and access to an existing **private AKS cluster**.
- Subscription permissions to add node pools (Contributor on the AKS resource group).
- A storage class named `managed-csi-premium` (default on AKS).

## Quick start

1. Edit the placeholders at the top of [01-RabbitMQAKS-AddNode.sh](01-RabbitMQAKS-AddNode.sh):

   ```bash
   SUBSCRIPTION_ID="<your-subscription-id>"
   RESOURCE_GROUP="<your-aks-rg>"
   AKS_NAME="<your-private-aks-name>"
   LOCATION="<your-region>"
   ```

2. **Change the default password** in [02-rabbitmq-classic-mirrored.yaml](02-rabbitmq-classic-mirrored.yaml) (in both the `rabbitmq-prod-default-user` Secret and the `rabbitmq-load-definitions` Secret). Do not commit real credentials — consider using Azure Key Vault + the Secrets Store CSI Driver.

3. Run the script step-by-step (it is intended to be executed interactively, not as a single run):

   ```bash
   bash 01-RabbitMQAKS-AddNode.sh
   ```

   The script will:
   - `az login` and set the subscription
   - fetch AKS credentials
   - add the `rmqnp` node pool (3 nodes, zones 1/2/3, labeled/tainted for RabbitMQ)
   - install the RabbitMQ Cluster Operator
   - apply `02-rabbitmq-classic-mirrored.yaml`
   - wait for pods and print cluster status

## Verification

```bash
# Pods, services, and volumes
kubectl -n rabbitmq-prod get pods -o wide
kubectl -n rabbitmq-prod get svc
kubectl -n rabbitmq-prod get pvc

# RabbitMQ cluster status
kubectl -n rabbitmq-prod exec -it rabbitmq-prod-server-0 -- rabbitmqctl cluster_status

# Mirroring policy
kubectl -n rabbitmq-prod exec -it rabbitmq-prod-server-0 -- rabbitmqctl list_policies
```

## Accessing RabbitMQ

Get the internal load balancer IP:

```bash
kubectl -n rabbitmq-prod get svc rabbitmq-prod
```

- **Management UI:** `http://<private-ilb-ip>:15672`
- **AMQP:** `<private-ilb-ip>:5672`
- **Credentials:**

  ```bash
  kubectl -n rabbitmq-prod get secret rabbitmq-prod-default-user -o jsonpath="{.data.username}" | base64 --decode; echo
  kubectl -n rabbitmq-prod get secret rabbitmq-prod-default-user -o jsonpath="{.data.password}" | base64 --decode; echo
  ```

Because the ILB is private, access it from a peered VNet, jumpbox, or VPN.

### Create a mirrored test queue

```bash
RABBIT_USER="admin"
RABBIT_PASS="ChangeThisToAStrongPassword123!"
RABBIT_HOST="<private-ilb-ip>"

curl -u "${RABBIT_USER}:${RABBIT_PASS}" \
  -H "content-type: application/json" \
  -X PUT \
  "http://${RABBIT_HOST}:15672/api/queues/%2F/ha.test" \
  -d '{"auto_delete":false,"durable":true,"arguments":{"x-queue-type":"classic"}}'
```

## Notes and caveats

- **Classic mirrored queues are deprecated** in RabbitMQ 3.x and removed in 4.x. For new deployments, prefer **quorum queues** or **streams**. This repo is intended for workloads that still require classic mirroring.
- The `stringData` secrets commit plaintext credentials — rotate the password before production use and move to Key Vault.
- `replicas: 3` combined with `requiredDuringSchedulingIgnoredDuringExecution` anti-affinity and `DoNotSchedule` zone spread requires exactly 3 schedulable nodes across 3 zones.

## Cleanup

```bash
kubectl delete -f 02-rabbitmq-classic-mirrored.yaml
kubectl delete -f https://github.com/rabbitmq/cluster-operator/releases/latest/download/cluster-operator.yml

az aks nodepool delete \
  --resource-group "$RESOURCE_GROUP" \
  --cluster-name "$AKS_NAME" \
  --name rmqnp
```
