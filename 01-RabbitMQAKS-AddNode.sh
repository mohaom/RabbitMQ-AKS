SUBSCRIPTION_ID="<your-subscription-id>"
RESOURCE_GROUP="<your-aks-rg>"
AKS_NAME="<your-private-aks-name>"
LOCATION="<your-region>"

SYSTEM_POOL_NAME="sysnp"
RABBIT_POOL_NAME="rmqnp"

SYSTEM_VM_SIZE="Standard_D4s_v5"
RABBIT_VM_SIZE="Standard_D4s_v5"

K8S_NAMESPACE="rabbitmq-prod"
RABBIT_CLUSTER_NAME="rabbitmq-prod"


ZONES="1 2 3"

# Azure login and AKS context

az login
az account set --subscription "$SUBSCRIPTION_ID"

az aks get-credentials \
  --resource-group "$RESOURCE_GROUP" \
  --name "$AKS_NAME" \
  --overwrite-existing

kubectl cluster-info

# Create a dedicated RabbitMQ User node pool

az aks nodepool add \
  --resource-group "$RESOURCE_GROUP" \
  --cluster-name "$AKS_NAME" \
  --name "$RABBIT_POOL_NAME" \
  --mode User \
  --node-count 3 \
  --node-vm-size "$RABBIT_VM_SIZE" \
  --os-type Linux \
  --os-sku Ubuntu \
  --labels workload=rabbitmq \
  --node-taints workload=rabbitmq:NoSchedule \
  --zones $ZONES

  # Verify node pools and nodes

  az aks nodepool list \
  --resource-group "$RESOURCE_GROUP" \
  --cluster-name "$AKS_NAME" \
  -o table

kubectl get nodes -L agentpool,topology.kubernetes.io/zone

# Check built-in storage classes

kubectl get storageclass

# Install the RabbitMQ Cluster Operator

kubectl apply -f "https://github.com/rabbitmq/cluster-operator/releases/latest/download/cluster-operator.yml"

# wait for the operator to be ready

kubectl -n rabbitmq-system rollout status deployment/rabbitmq-cluster-operator --timeout=300s
kubectl get crd | grep rabbitmq.com

# Deploy a RabbitMQ cluster using the custom resource definition

kubectl apply -f rabbitmq-classic-mirrored.yaml

# Check the RabbitMQ cluster status

kubectl -n rabbitmq-prod get pod -w

# verify custom resource status

kubectl -n rabbitmq-prod get rabbitmqcluster rabbitmq-prod -o yaml

# Verify the cluster is healthy

kubectl -n rabbitmq-prod get pods -o wide
kubectl -n rabbitmq-prod get svc
kubectl -n rabbitmq-prod get pvc

# Check RabbbitMQ Cluster Status

kubectl -n rabbitmq-prod exec -it rabbitmq-prod-server-0 -- rabbitmqctl cluster_status

# Check The mirroring policy loaded

kubectl -n rabbitmq-prod exec -it rabbitmq-prod-server-0 -- rabbitmqctl list_policies

# Check the operator-created admin credentials

kubectl -n rabbitmq-prod get secret rabbitmq-prod-default-user -o jsonpath="{.data.username}" | base64 --decode; echo
kubectl -n rabbitmq-prod get secret rabbitmq-prod-default-user -o jsonpath="{.data.password}" | base64 --decode; echo

# Get the private management endpoint

kubectl -n rabbitmq-prod get svc rabbitmq-prod

http://<private-ilb-ip>:15672

# Validating Queues :

RABBIT_USER="admin"
RABBIT_PASS="ChangeThisToAStrongPassword123!"
RABBIT_HOST="<private-ilb-ip>"

curl -u "${RABBIT_USER}:${RABBIT_PASS}" \
  -H "content-type: application/json" \
  -X PUT \
  "http://${RABBIT_HOST}:15672/api/queues/%2F/ha.test" \
  -d '{"auto_delete":false,"durable":true,"arguments":{"x-queue-type":"classic"}}'