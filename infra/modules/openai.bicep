@description('Regiao do Azure OpenAI / Foundry. gpt-4o costuma nao estar em brazilsouth.')
param location string

@description('Nome do ambiente azd.')
param environmentName string

@description('Nome da conta Cognitive Services (OpenAI).')
param accountName string

@description('Subdominio customizado do endpoint (unico globalmente).')
param customSubDomainName string

@description('Nome do deployment (AZURE_OPENAI_DEPLOYMENT).')
param deploymentName string = 'gpt-4o'

@description('Nome do modelo no catalogo Foundry.')
param modelName string = 'gpt-4o'

@description('Versao do modelo.')
param modelVersion string = '2024-08-06'

@description('SKU do deployment (GlobalStandard ou Standard).')
param skuName string = 'GlobalStandard'

@description('Capacidade em milhares de tokens por minuto.')
param capacity int = 10

@description('Deployment de embedding da base de conhecimento (AZURE_OPENAI_EMBEDDING_DEPLOYMENT). Vazio = sem embedding; a busca dos agentes usa so texto.')
param embeddingDeploymentName string = 'text-embedding-3-small'

@description('Modelo de embedding. 1536 dimensoes: tem de bater com vector(1536) no schema kb.')
param embeddingModelName string = 'text-embedding-3-small'

@description('Versao do modelo de embedding.')
param embeddingModelVersion string = '1'

@description('Capacidade (mil tokens/min) do deployment de embedding. Cobra por token, sem custo fixo.')
param embeddingCapacity int = 50

@description('Deployments extras dos niveis de modelo do chat: [{ name, version }]. O nome do deployment e o do modelo.')
param tierModels array = []

@description('Capacidade (mil tokens/min) de cada deployment de nivel. GlobalStandard cobra so por token. Um unico pedido de relatorio passa de 50 mil tokens (429 no teste de 2026-12-04); a cota por modelo era 250 mil, o que comporta dev e prod com 120.')
param tierCapacity int = 120

resource account 'Microsoft.CognitiveServices/accounts@2024-10-01' = {
  name: accountName
  location: location
  sku: {
    name: 'S0'
  }
  kind: 'OpenAI'
  tags: {
    'azd-env-name': environmentName
    'azd-service-name': 'openai'
  }
  properties: {
    customSubDomainName: customSubDomainName
    publicNetworkAccess: 'Enabled'
    disableLocalAuth: false
  }
}

resource deployment 'Microsoft.CognitiveServices/accounts/deployments@2024-10-01' = {
  parent: account
  name: deploymentName
  sku: {
    name: skuName
    capacity: capacity
  }
  properties: {
    model: {
      format: 'OpenAI'
      name: modelName
      version: modelVersion
    }
  }
}

// Depois do deployment do chat: a Azure recusa operacoes de deployment
// concorrentes na mesma conta.
resource embeddingDeployment 'Microsoft.CognitiveServices/accounts/deployments@2024-10-01' = if (!empty(embeddingDeploymentName)) {
  parent: account
  name: !empty(embeddingDeploymentName) ? embeddingDeploymentName : 'sem-embedding'
  dependsOn: [
    deployment
  ]
  sku: {
    name: skuName
    capacity: embeddingCapacity
  }
  properties: {
    model: {
      format: 'OpenAI'
      name: embeddingModelName
      version: embeddingModelVersion
    }
  }
}

// Um por vez e depois do embedding: a Azure recusa operacoes concorrentes na conta.
@batchSize(1)
resource tierDeployments 'Microsoft.CognitiveServices/accounts/deployments@2024-10-01' = [for tier in tierModels: {
  parent: account
  name: tier.name
  dependsOn: [
    deployment
    embeddingDeployment
  ]
  sku: {
    name: skuName
    capacity: tierCapacity
  }
  properties: {
    model: {
      format: 'OpenAI'
      name: tier.name
      version: tier.version
    }
  }
}]

output endpoint string = account.properties.endpoint
output deploymentName string = deployment.name
output embeddingDeploymentName string = !empty(embeddingDeploymentName) ? embeddingDeploymentName : ''
output accountName string = account.name
