resource "aws_cloudwatch_log_group" "log_group" {
  name              = "/ecs/${var.APP_IDENT}"
  retention_in_days = var.LOG_RETENTION_DAYS
}

# Written by ECS itself when Container Insights is on. Declared here so it expires.
resource "aws_cloudwatch_log_group" "container_insights" {
  name              = "/aws/ecs/containerinsights/${var.APP_IDENT}/performance"
  retention_in_days = var.LOG_RETENTION_DAYS
}
