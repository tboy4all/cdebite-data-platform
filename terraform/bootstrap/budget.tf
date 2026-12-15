# =============================================================================
# budget.tf: a cost guardrail for your PERSONAL AWS account.
#
# You pay this bill now, so the first thing we create is an alarm.
# AWS Budgets emails you when spend crosses a threshold. It does NOT stop
# resources; it warns you early so a forgotten resource can't run up a bill.
# Expected spend for this project: S3 + SSM standard + IAM ≈ $0-1 per month.
# =============================================================================

resource "aws_budgets_budget" "monthly" {
  name         = "${var.project}-${var.owner}-monthly-budget"
  budget_type  = "COST"
  limit_amount = var.monthly_budget_usd # string, e.g. "10"
  limit_unit   = "USD"
  time_unit    = "MONTHLY"

  # Alert 1: ACTUAL spend has passed 50% of the limit.
  notification {
    comparison_operator        = "GREATER_THAN"
    threshold                  = 50
    threshold_type             = "PERCENTAGE"
    notification_type          = "ACTUAL"
    subscriber_email_addresses = [var.budget_alert_email]
  }

  # Alert 2: AWS FORECASTS that you will pass 100% by the end of the month.
  # A forecast alert warns you days before the money is actually spent.
  notification {
    comparison_operator        = "GREATER_THAN"
    threshold                  = 100
    threshold_type             = "PERCENTAGE"
    notification_type          = "FORECASTED"
    subscriber_email_addresses = [var.budget_alert_email]
  }
}
