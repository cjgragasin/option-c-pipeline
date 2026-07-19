# =============================================================
# OPTION C — Event-Driven PDF Processing Pipeline
# Enhancement for GenAI QnA Bot
# Connects to existing: cjgragasin.ai.project S3 + genai-qna-bot Lambda
# =============================================================

terraform {
  required_version = ">= 1.0"
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.0"
    }
    archive = {
      source  = "hashicorp/archive"
      version = "~> 2.0"
    }
  }
}

provider "aws" {
  region = var.region
}

# =============================================================
# REFERENCE EXISTING RESOURCES (not creating, just reading)
# =============================================================

data "aws_s3_bucket" "existing" {
  bucket = var.existing_bucket_name
}

data "aws_lambda_function" "qna_bot" {
  function_name = var.existing_lambda_name
}

# =============================================================
# SQS QUEUE — buffers PDF processing jobs
# =============================================================

resource "aws_sqs_queue" "pdf_queue" {
  name                       = "${var.project_name}-pdf-queue"
  visibility_timeout_seconds = 300 # Must be >= Lambda timeout
  message_retention_seconds  = 3600 # Keep messages for 1 hour

  tags = { Name = "${var.project_name}-pdf-queue" }
}

# Dead letter queue — catches failed messages after 3 attempts
resource "aws_sqs_queue" "pdf_dlq" {
  name = "${var.project_name}-pdf-dlq"
  tags = { Name = "${var.project_name}-pdf-dlq" }
}

resource "aws_sqs_queue_redrive_policy" "pdf_queue" {
  queue_url = aws_sqs_queue.pdf_queue.id
  redrive_policy = jsonencode({
    deadLetterTargetArn = aws_sqs_queue.pdf_dlq.arn
    maxReceiveCount     = 3
  })
}

# =============================================================
# DYNAMODB — stores indexed document content
# =============================================================

resource "aws_dynamodb_table" "documents" {
  name         = "${var.project_name}-documents"
  billing_mode = "PAY_PER_REQUEST"
  hash_key     = "filename"

  attribute {
    name = "filename"
    type = "S"
  }

  tags = { Name = "${var.project_name}-documents" }
}

# =============================================================
# IAM ROLE — PDF Processor Lambda
# =============================================================

resource "aws_iam_role" "processor" {
  name = "${var.project_name}-processor-role"
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Action    = "sts:AssumeRole"
      Effect    = "Allow"
      Principal = { Service = "lambda.amazonaws.com" }
    }]
  })
}

resource "aws_iam_role_policy" "processor" {
  name = "${var.project_name}-processor-policy"
  role = aws_iam_role.processor.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect   = "Allow"
        Action   = ["s3:GetObject"]
        Resource = "${data.aws_s3_bucket.existing.arn}/*"
      },
      {
        Effect   = "Allow"
        Action   = ["textract:DetectDocumentText"]
        Resource = "*"
      },
      {
        Effect   = "Allow"
        Action   = ["sqs:SendMessage"]
        Resource = aws_sqs_queue.pdf_queue.arn
      },
      {
        Effect   = "Allow"
        Action   = ["logs:CreateLogGroup", "logs:CreateLogStream", "logs:PutLogEvents"]
        Resource = "arn:aws:logs:*:*:*"
      }
    ]
  })
}

# =============================================================
# IAM ROLE — PDF Indexer Lambda
# =============================================================

resource "aws_iam_role" "indexer" {
  name = "${var.project_name}-indexer-role"
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Action    = "sts:AssumeRole"
      Effect    = "Allow"
      Principal = { Service = "lambda.amazonaws.com" }
    }]
  })
}

resource "aws_iam_role_policy" "indexer" {
  name = "${var.project_name}-indexer-policy"
  role = aws_iam_role.indexer.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect   = "Allow"
        Action   = ["dynamodb:PutItem", "dynamodb:GetItem"]
        Resource = aws_dynamodb_table.documents.arn
      },
      {
        Effect = "Allow"
        Action = [
          "sqs:ReceiveMessage",
          "sqs:DeleteMessage",
          "sqs:GetQueueAttributes"
        ]
        Resource = aws_sqs_queue.pdf_queue.arn
      },
      {
        Effect   = "Allow"
        Action   = ["logs:CreateLogGroup", "logs:CreateLogStream", "logs:PutLogEvents"]
        Resource = "arn:aws:logs:*:*:*"
      }
    ]
  })
}

# =============================================================
# LAMBDA — PDF Processor (S3 → SQS)
# =============================================================

data "archive_file" "processor_zip" {
  type        = "zip"
  source_dir  = "${path.module}/lambda_processor"
  output_path = "${path.module}/processor.zip"
}

resource "aws_lambda_function" "processor" {
  function_name    = "${var.project_name}-pdf-processor"
  role             = aws_iam_role.processor.arn
  runtime          = "python3.12"
  handler          = "handler.lambda_handler"
  filename         = data.archive_file.processor_zip.output_path
  source_code_hash = data.archive_file.processor_zip.output_base64sha256
  timeout          = 300 # PDFs can take time to process

  environment {
    variables = {
      BUCKET_NAME    = var.existing_bucket_name
      SQS_QUEUE_URL  = aws_sqs_queue.pdf_queue.url
      GEMINI_API_KEY = var.gemini_api_key
      REGION         = var.region
    }
  }

  tags = { Name = "${var.project_name}-pdf-processor" }
}

# Allow S3 to invoke the processor Lambda
resource "aws_lambda_permission" "s3_invoke" {
  statement_id  = "AllowS3Invoke"
  action        = "lambda:InvokeFunction"
  function_name = aws_lambda_function.processor.function_name
  principal     = "s3.amazonaws.com"
  source_arn    = data.aws_s3_bucket.existing.arn
}

# S3 event notification — trigger processor on PDF upload
resource "aws_s3_bucket_notification" "pdf_upload" {
  bucket = data.aws_s3_bucket.existing.id

  lambda_function {
    lambda_function_arn = aws_lambda_function.processor.arn
    events              = ["s3:ObjectCreated:*"]
    filter_suffix       = ".pdf"
  }

  depends_on = [aws_lambda_permission.s3_invoke]
}

# =============================================================
# LAMBDA — PDF Indexer (SQS → DynamoDB)
# =============================================================

data "archive_file" "indexer_zip" {
  type        = "zip"
  source_dir  = "${path.module}/lambda_indexer"
  output_path = "${path.module}/indexer.zip"
}

resource "aws_lambda_function" "indexer" {
  function_name    = "${var.project_name}-pdf-indexer"
  role             = aws_iam_role.indexer.arn
  runtime          = "python3.12"
  handler          = "handler.lambda_handler"
  filename         = data.archive_file.indexer_zip.output_path
  source_code_hash = data.archive_file.indexer_zip.output_base64sha256
  timeout          = 60

  environment {
    variables = {
      TABLE_NAME = aws_dynamodb_table.documents.name
      REGION     = var.region
    }
  }

  tags = { Name = "${var.project_name}-pdf-indexer" }
}

# SQS triggers the indexer Lambda
resource "aws_lambda_event_source_mapping" "sqs_to_indexer" {
  event_source_arn = aws_sqs_queue.pdf_queue.arn
  function_name    = aws_lambda_function.indexer.arn
  batch_size       = 1 # Process one PDF at a time
}

# =============================================================
# UPDATE EXISTING QNA BOT — add DynamoDB access
# =============================================================

resource "aws_iam_role_policy" "qna_dynamodb" {
  name = "${var.project_name}-qna-dynamodb-policy"
  role = var.existing_lambda_role_name

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect   = "Allow"
      Action   = ["dynamodb:GetItem", "dynamodb:Query"]
      Resource = aws_dynamodb_table.documents.arn
    }]
  })
}
