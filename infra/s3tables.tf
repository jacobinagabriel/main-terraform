# Athena's (and every Glue client's) view of Amazon S3 Tables: the account-wide
# federated catalog that the console calls "integration with AWS analytics services",
# one per account and Region. Every table bucket shows up in it as the catalog
# "s3tablescatalog/<bucket>", for example
#   SELECT * FROM "s3tablescatalog/<table-bucket>"."<namespace>"."<table>"
#
# IAM access only, like the rest of the account's Glue catalog: IAM_ALLOWED_PRINCIPALS
# keeps Lake Formation out of the way, so IAM policies with s3tables and glue actions
# decide who reads what.

data "aws_caller_identity" "current" {}

resource "aws_glue_catalog" "s3tables" {
  name        = "s3tablescatalog"
  description = "S3 Tables table buckets of this account, for Athena and other Glue clients"

  federated_catalog {
    identifier      = "arn:aws:s3tables:${var.aws_region}:${data.aws_caller_identity.current.account_id}:bucket/*"
    connection_name = "aws:s3tables"
  }

  create_database_default_permissions {
    permissions = ["ALL"]

    principal {
      data_lake_principal_identifier = "IAM_ALLOWED_PRINCIPALS"
    }
  }

  create_table_default_permissions {
    permissions = ["ALL"]

    principal {
      data_lake_principal_identifier = "IAM_ALLOWED_PRINCIPALS"
    }
  }

  allow_full_table_external_data_access = "True"

  tags = local.common_tags
}
