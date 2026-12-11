targetScope = 'resourceGroup'

@description('Nome do ambiente azd, por exemplo dev ou prod.')
param environmentName string

@description('Regiao Azure dos recursos.')
param location string = resourceGroup().location

@description('Regiao do Azure Static Web App. SWA nao esta disponivel em todas as regioes.')
param staticWebAppLocation string = 'eastus2'

@allowed([
  'dev'
  'prod'
])
@description('Tipo do ambiente para diferenciar escala e SKU.')
param environmentType string = 'dev'

@secure()
@minLength(12)
@description('Senha do administrador do PostgreSQL Flexible Server. So usada quando environmentType == prod.')
param postgresAdminPassword string

@secure()
@description('Connection string PostgreSQL pronta (ex: Supabase) usada quando environmentType == dev, no lugar de provisionar o Postgres do Azure.')
param devDatabaseConnectionString string = ''

@secure()
@minLength(32)
@description('Chave usada pela API para emitir/validar JWT.')
param jwtSecretKey string

@description('Origem CORS principal. Quando vazio, usa a URL default do Static Web App.')
param corsAllowedOrigin string = ''

@description('Imagem inicial do Container App. O pipeline troca para ghcr.io apos o primeiro provision.')
param initialContainerImage string = 'mcr.microsoft.com/azuredocs/containerapps-helloworld:latest'

@description('Dominio customizado da API. Vazio = sem dominio custom.')
param apiCustomDomainName string = ''

@description('Resource ID do managed certificate do dominio customizado da API.')
param apiCustomDomainCertificateId string = ''

@description('Dominio customizado dos agentes. Vazio = sem dominio custom.')
param agentsCustomDomainName string = ''

@description('Resource ID do managed certificate do dominio customizado dos agentes.')
param agentsCustomDomainCertificateId string = ''

@description('Quando true, cria Azure OpenAI e o Container App dos agentes. O workflow sm-tech-agents liga isso; nos pipelines de back/front o script ensure-container-apps-state.sh liga quando o Container App dos agentes ja existe (senao o provision deles apagaria a URL dos agentes da API).')
param deployAiAgents string = 'false'

@description('"false" = o provision so consulta a conta Azure OpenAI ja existente, sem criar nem atualizar conta e deployments. O script ensure-container-apps-state.sh usa isso nos pipelines de back/front; o do sm-tech-agents mantem "true". So vale com deployAiAgents "true".')
param openaiProvision string = 'true'

@description('Regiao do Azure OpenAI. gpt-4o raramente esta em brazilsouth.')
param openaiLocation string = 'eastus2'

@description('Modelo do catalogo Foundry. Vazio = gpt-4.1-mini em dev (custo minimo, so teste) e gpt-4o em prod. gpt-4o-mini 2024-07-18 e gpt-4o 2024-08-06 estao "Deprecating" e a Azure recusa deployment novo deles.')
param openaiModelName string = ''

@description('Nome do deployment Foundry (AZURE_OPENAI_DEPLOYMENT). Vazio = mesmo nome do modelo.')
param openaiDeploymentName string = ''

@description('Versao do modelo no catalogo. Vazio = versao padrao do modelo escolhido.')
param openaiModelVersion string = ''

@description('SKU do deployment. GlobalStandard e o mais comum para gpt-4o PAYG.')
param openaiSkuName string = 'GlobalStandard'

@description('Deployment de embedding da base de conhecimento dos agentes (pgvector). Vazio = sem embedding, busca so por texto.')
param openaiEmbeddingDeploymentName string = 'text-embedding-3-small'

@description('Niveis de modelo escolhidos no chat dos agentes: modelo de cada um (o deployment leva o mesmo nome). "nenhum" desliga o nivel; com os tres desligados o chat usa so o openaiModelName.')
param openaiEconomyModel string = 'gpt-5.6-luna'
param openaiBalancedModel string = 'gpt-5.6-terra'
param openaiAdvancedModel string = 'gpt-5.6-sol'

@description('Nivel usado quando o usuario nao escolhe.')
@allowed([
  'economico'
  'equilibrado'
  'avancado'
])
param openaiDefaultTier string = 'economico'

@description('Imagem do Container App de agentes. O script ensure-container-apps-state.sh repassa a imagem em uso para o provision nao voltar ao helloworld.')
param agentsInitialContainerImage string = 'mcr.microsoft.com/azuredocs/containerapps-helloworld:latest'

var resourceToken = uniqueString(subscription().id, resourceGroup().id, environmentName)
var namePrefix = toLower('smtech-${environmentName}')
var postgresAdministratorLogin = 'smtechadmin'
var postgresDatabaseName = 'SmTechHospital'
var enableAiAgents = toLower(deployAiAgents) == 'true'
var manageOpenAi = enableAiAgents && toLower(openaiProvision) != 'false'
var openaiAccountName = take(replace(toLower('smt${environmentName}oai${resourceToken}'), '-', ''), 24)
var agentsContainerAppName = take('${namePrefix}-agt-${resourceToken}', 32)
var effectiveOpenaiModelName = !empty(openaiModelName) ? openaiModelName : (environmentType == 'prod' ? 'gpt-4o' : 'gpt-4.1-mini')
var effectiveOpenaiDeploymentName = !empty(openaiDeploymentName) ? openaiDeploymentName : effectiveOpenaiModelName
var defaultOpenaiModelVersions = {
  'gpt-4o': '2024-11-20'
  'gpt-4.1': '2025-04-14'
  'gpt-4.1-mini': '2025-04-14'
  'gpt-4.1-nano': '2025-04-14'
  'gpt-5.4-mini': '2026-03-17'
  'gpt-5.4-nano': '2026-03-17'
  'gpt-5.6-luna': '2026-07-09'
  'gpt-5.6-terra': '2026-07-09'
  'gpt-5.6-sol': '2026-07-09'
}
var economyModel = openaiEconomyModel == 'nenhum' ? '' : openaiEconomyModel
var balancedModel = openaiBalancedModel == 'nenhum' ? '' : openaiBalancedModel
var advancedModel = openaiAdvancedModel == 'nenhum' ? '' : openaiAdvancedModel
// union remove repetidos; o deployment principal ja existe e nao entra de novo.
var tierModelNames = filter(union([economyModel], [balancedModel], [advancedModel]), name => !empty(name) && name != effectiveOpenaiDeploymentName)
var tierModels = map(tierModelNames, name => {
  name: name
  version: defaultOpenaiModelVersions[name]
})
var effectiveOpenaiModelVersion = !empty(openaiModelVersion) ? openaiModelVersion : defaultOpenaiModelVersions[effectiveOpenaiModelName]

// Em dev usamos um Postgres gratuito externo (ex: Supabase) via devDatabaseConnectionString
// para nao pagar pelo Flexible Server do Azure num ambiente que e so para teste.
module postgres 'modules/postgres.bicep' = if (environmentType == 'prod') {
  name: 'postgres'
  params: {
    location: location
    environmentName: environmentName
    serverName: take('${replace(namePrefix, '-', '')}pg${resourceToken}', 63)
    databaseName: postgresDatabaseName
    administratorLogin: postgresAdministratorLogin
    administratorLoginPassword: postgresAdminPassword
    environmentType: environmentType
  }
}

module web 'modules/static-web-app.bicep' = {
  name: 'static-web-app'
  params: {
    location: staticWebAppLocation
    environmentName: environmentName
    staticWebAppName: take('${namePrefix}-web-${resourceToken}', 60)
    serviceName: 'web'
    skuName: environmentType == 'prod' ? 'Standard' : 'Free'
  }
}

// Site institucional: so em prod, sempre Free (dominio custom suportado no Free).
module site 'modules/static-web-app.bicep' = if (environmentType == 'prod') {
  name: 'static-web-app-site'
  params: {
    location: staticWebAppLocation
    environmentName: environmentName
    staticWebAppName: take('${namePrefix}-site-${resourceToken}', 60)
    serviceName: 'site'
    skuName: 'Free'
  }
}

var postgresConnectionString = environmentType == 'prod'
  ? 'Host=${postgres!.outputs.host};Port=5432;Database=${postgres!.outputs.databaseName};Username=${postgres!.outputs.administratorLogin};Password=${postgresAdminPassword};SSL Mode=Require;Trust Server Certificate=true;Pooling=true;'
  : devDatabaseConnectionString
var effectiveCorsAllowedOrigin = empty(corsAllowedOrigin) ? 'https://${web.outputs.defaultHostname}' : corsAllowedOrigin

module api 'modules/container-apps.bicep' = {
  name: 'container-apps'
  params: {
    location: location
    environmentName: environmentName
    environmentType: environmentType
    containerAppName: take('${namePrefix}-api-${resourceToken}', 32)
    containerAppsEnvironmentName: take('${namePrefix}-cae-${resourceToken}', 60)
    initialContainerImage: initialContainerImage
    postgresConnectionString: postgresConnectionString
    jwtSecretKey: jwtSecretKey
    corsAllowedOrigin: effectiveCorsAllowedOrigin
    apiCustomDomainName: apiCustomDomainName
    apiCustomDomainCertificateId: apiCustomDomainCertificateId
    agentsContainerAppName: enableAiAgents ? agentsContainerAppName : ''
    agentsCustomDomainName: agentsCustomDomainName
  }
}

module openai 'modules/openai.bicep' = if (manageOpenAi) {
  name: 'openai'
  params: {
    location: openaiLocation
    environmentName: environmentName
    accountName: openaiAccountName
    customSubDomainName: openaiAccountName
    deploymentName: effectiveOpenaiDeploymentName
    modelName: effectiveOpenaiModelName
    modelVersion: effectiveOpenaiModelVersion
    skuName: openaiSkuName
    embeddingDeploymentName: openaiEmbeddingDeploymentName
    // GlobalStandard cobra so por token; capacidade (TPM) maior nao gera custo fixo.
    capacity: environmentType == 'prod' ? 30 : 50
    tierModels: tierModels
  }
}

// Conta lida sem declarar recurso: quando openaiProvision e "false" os dados vem daqui.
resource openAiExisting 'Microsoft.CognitiveServices/accounts@2024-10-01' existing = if (enableAiAgents && !manageOpenAi) {
  // O nome sempre tem o prefixo do ambiente e o token; o aviso de tamanho nao se aplica.
  #disable-next-line BCP334
  name: openaiAccountName
}
var openaiEndpoint = manageOpenAi ? openai!.outputs.endpoint : openAiExisting!.properties.endpoint
var openaiChatDeployment = manageOpenAi ? openai!.outputs.deploymentName : effectiveOpenaiDeploymentName

module agents 'modules/agents-app.bicep' = if (enableAiAgents) {
  name: 'agents-app'
  params: {
    location: location
    environmentName: environmentName
    environmentType: environmentType
    containerAppName: agentsContainerAppName
    containerAppsEnvironmentId: api.outputs.containerAppsEnvironmentId
    initialContainerImage: agentsInitialContainerImage
    jwtSecretKey: jwtSecretKey
    smtechApiUrl: api.outputs.apiUri
    // SPA pode ser aberto pelo dominio custom ou pelo host padrao do SWA.
    corsAllowedOrigin: effectiveCorsAllowedOrigin == 'https://${web.outputs.defaultHostname}'
      ? effectiveCorsAllowedOrigin
      : '${effectiveCorsAllowedOrigin},https://${web.outputs.defaultHostname}'
    databaseConnectionString: postgresConnectionString
    customDomainName: agentsCustomDomainName
    customDomainCertificateId: agentsCustomDomainCertificateId
    azureOpenAiEndpoint: openaiEndpoint
    azureOpenAiAccountName: manageOpenAi ? openai!.outputs.accountName : openaiAccountName
    azureOpenAiDeployment: openaiChatDeployment
    azureOpenAiEconomyDeployment: economyModel
    azureOpenAiBalancedDeployment: balancedModel
    azureOpenAiAdvancedDeployment: advancedModel
    defaultModelTier: openaiDefaultTier
    azureOpenAiEmbeddingDeployment: manageOpenAi ? openai!.outputs.embeddingDeploymentName : openaiEmbeddingDeploymentName
  }
}

output API_CONTAINER_APP_NAME string = api.outputs.containerAppName
output API_URI string = api.outputs.apiUri
output WEB_URI string = 'https://${web.outputs.defaultHostname}'
output SITE_URI string = environmentType == 'prod' ? 'https://${site!.outputs.defaultHostname}' : ''
output AGENTS_URI string = enableAiAgents ? agents!.outputs.agentsUri : ''
output AGENTS_CONTAINER_APP_NAME string = enableAiAgents ? agents!.outputs.containerAppName : ''
output OPENAI_ENDPOINT string = enableAiAgents ? openaiEndpoint : ''
output OPENAI_DEPLOYMENT string = enableAiAgents ? openaiChatDeployment : ''

output POSTGRES_HOST string = environmentType == 'prod' ? postgres!.outputs.host : ''
output POSTGRES_DB string = environmentType == 'prod' ? postgres!.outputs.databaseName : ''
output POSTGRES_USER string = environmentType == 'prod' ? postgres!.outputs.administratorLogin : ''
@secure()
output POSTGRES_PASSWORD string = environmentType == 'prod' ? postgresAdminPassword : ''
