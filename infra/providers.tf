# Subscription is taken from the environment (ARM_SUBSCRIPTION_ID) or the
# active `az` login context, so no subscription ID is hardcoded here.
provider "azurerm" {
  features {}
}

provider "random" {}
