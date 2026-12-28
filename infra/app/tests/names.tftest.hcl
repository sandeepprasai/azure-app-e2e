mock_provider "azurerm" {}

variables {
  subscription_id         = "00000000-0000-0000-0000-000000000000"
  app_resource_group_name = "learning"
}

run "longest_valid_app_name" {
  command = plan

  variables {
    app_name = "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
  }

  assert {
    condition     = length(azurerm_service_plan.app.name) == 60
    error_message = "The generated service plan name must fit Azure's 60-character limit."
  }
}

run "app_name_too_long" {
  command = plan

  variables {
    app_name = "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
  }

  expect_failures = [var.app_name]
}
