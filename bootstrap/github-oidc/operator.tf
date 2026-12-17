# --- Operator access to cdc-iceberg-bench ------------------------------------------
# What a person (or a local session) needs to check the benchmark's data and pipelines:
# reads, plus starting the merge job and the source-counts task. Deploys stay with the
# deploy role. Terraform can't attach it: the terraform-main permission set lives in
# IAM Identity Center, where it's referenced by this policy's name (see the README).

locals {
  bench = "cdc-iceberg-bench"

  # ARN prefix per service, e.g. local.bench_arn.glue = "arn:aws:glue:<region>:<account>"
  bench_arn = {
    for service in ["athena", "ecs", "firehose", "glue", "kinesis"] :
    service => "arn:aws:${service}:${var.aws_region}:${local.account_id}"
  }

  bench_databases = ["dms_stream_bronze", "dms_stream_silver", "dms_batch_bronze", "dms_batch_silver"]

  # The bucket's suffix is generated. Bucket names are global, so every statement on
  # it also requires the bucket to be in this account.
  bench_lake_arn = "arn:aws:s3:::${local.bench}-lake-*"
}

data "aws_iam_policy_document" "bench_operator" {
  #checkov:skip=CKV_AWS_356:DescribeOnly only: list and describe calls, most of which don't support resource-level permissions.

  statement {
    sid = "DescribeOnly"
    actions = [
      "athena:ListWorkGroups",
      "dms:DescribeConnections",
      "dms:DescribeEndpoints",
      "dms:DescribeReplicationInstances",
      "dms:DescribeReplicationTasks",
      "dms:DescribeTableStatistics",
      "firehose:ListDeliveryStreams",
      "kinesis:ListStreams",
    ]
    resources = ["*"]
  }

  statement {
    sid = "QueryInWorkgroup"
    actions = [
      "athena:GetQueryExecution",
      "athena:GetQueryResults",
      "athena:GetWorkGroup",
      "athena:StartQueryExecution",
      "athena:StopQueryExecution",
    ]
    resources = ["${local.bench_arn.athena}:workgroup/${local.bench}"]
  }

  # Listing databases is authorized on all of them.
  statement {
    sid       = "ListDatabases"
    actions   = ["glue:GetDatabase", "glue:GetDatabases"]
    resources = ["${local.bench_arn.glue}:catalog", "${local.bench_arn.glue}:database/*"]
  }

  statement {
    sid     = "ReadTables"
    actions = ["glue:GetPartitions", "glue:GetTable", "glue:GetTables"]
    resources = concat(
      ["${local.bench_arn.glue}:catalog"],
      [for db in local.bench_databases : "${local.bench_arn.glue}:database/${db}"],
      [for db in local.bench_databases : "${local.bench_arn.glue}:table/${db}/*"],
    )
  }

  statement {
    sid       = "ReadLake"
    actions   = ["s3:GetBucketLocation", "s3:GetObject", "s3:ListBucket"]
    resources = [local.bench_lake_arn, "${local.bench_lake_arn}/*"]

    condition {
      test     = "StringEquals"
      variable = "aws:ResourceAccount"
      values   = [local.account_id]
    }
  }

  statement {
    sid       = "WriteQueryResults"
    actions   = ["s3:AbortMultipartUpload", "s3:PutObject"]
    resources = ["${local.bench_lake_arn}/athena-results/*"]

    condition {
      test     = "StringEquals"
      variable = "aws:ResourceAccount"
      values   = [local.account_id]
    }
  }

  statement {
    sid = "ReadStreams"
    actions = [
      "firehose:DescribeDeliveryStream",
      "kinesis:DescribeStreamSummary",
      "kinesis:GetRecords",
      "kinesis:GetShardIterator",
      "kinesis:ListShards",
    ]
    resources = [
      "${local.bench_arn.firehose}:deliverystream/${local.bench}-*",
      "${local.bench_arn.kinesis}:stream/${local.bench}-*",
    ]
  }

  statement {
    sid = "RunMergeJob"
    actions = [
      "glue:GetJob",
      "glue:GetJobRun",
      "glue:GetJobRuns",
      "glue:GetTrigger",
      "glue:StartJobRun",
    ]
    resources = [
      "${local.bench_arn.glue}:job/${local.bench}-dms-batch-merge",
      "${local.bench_arn.glue}:trigger/${local.bench}-dms-batch-schedule",
    ]
  }

  # make source-counts; not db-setup or db-teardown, which the deploy workflow runs.
  statement {
    sid       = "RunSourceCounts"
    actions   = ["ecs:RunTask"]
    resources = ["${local.bench_arn.ecs}:task-definition/${local.bench}-source-counts:*"]

    condition {
      test     = "ArnEquals"
      variable = "ecs:cluster"
      values   = ["${local.bench_arn.ecs}:cluster/${local.bench}"]
    }
  }

  statement {
    sid       = "WatchSourceCounts"
    actions   = ["ecs:DescribeTasks"]
    resources = ["${local.bench_arn.ecs}:task/${local.bench}/*"]
  }
}

# The name must not start with an app role prefix (var.app_role_prefixes): the deploy
# role can edit those policies, so a pipeline could widen a person's access.
resource "aws_iam_policy" "bench_operator" {
  name        = "terraform-main-cdc-bench"
  description = "Check the cdc-iceberg-bench data and pipelines (attached to the terraform-main permission set)"
  policy      = data.aws_iam_policy_document.bench_operator.json
}
