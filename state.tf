locals {
  state_kms = try(var.state_bucket.kms_key_alias, null) != null
}

module "state_bucket" {
  count   = var.state_bucket == null ? 0 : 1
  source  = "terraform-aws-modules/s3-bucket/aws"
  version = "5.18.0"

  bucket = var.state_bucket.name
  tags   = var.tags

  # Public access is blocked by the module's defaults.
  versioning = {
    enabled = true
  }
  lifecycle_rule = var.state_bucket.noncurrent_version_days == null ? [] : [{
    id                            = "expire-noncurrent-state"
    enabled                       = true
    filter                        = {} # whole bucket
    noncurrent_version_expiration = { days = var.state_bucket.noncurrent_version_days }
  }]

  attach_deny_insecure_transport_policy = true
  attach_require_latest_tls_policy      = true
  server_side_encryption_configuration = {
    rule = {
      apply_server_side_encryption_by_default = {
        sse_algorithm     = local.state_kms ? "aws:kms" : "AES256"
        kms_master_key_id = local.state_kms ? aws_kms_key.state[0].arn : null
      }
    }
  }
}

# Description and no explicit policy (the default key policy) match common
# hand-made state keys, so an existing key imports without replacement.
resource "aws_kms_key" "state" {
  count               = local.state_kms ? 1 : 0
  description         = "Terraform state key"
  enable_key_rotation = true
  tags                = var.tags
}

resource "aws_kms_alias" "state" {
  count         = local.state_kms ? 1 : 0
  name          = "alias/${var.state_bucket.kms_key_alias}"
  target_key_id = aws_kms_key.state[0].key_id
}

# ReadOnlyAccess has no kms:Decrypt, so without this the plan role can't read state.
resource "aws_iam_role_policy" "plan_state_kms" {
  count = local.state_kms && var.github != null ? 1 : 0
  name  = "terraform-state-kms"
  role  = var.github.plan_role_name
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect   = "Allow"
      Action   = "kms:Decrypt"
      Resource = aws_kms_key.state[0].arn
    }]
  })

  depends_on = [module.oidc]
}
