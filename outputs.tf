output "sqs_queue_url" {
  description = "SQS queue URL"
  value       = aws_sqs_queue.pdf_queue.url
}

output "sqs_dlq_url" {
  description = "Dead letter queue URL — check here if processing fails"
  value       = aws_sqs_queue.pdf_dlq.url
}

output "dynamodb_table_name" {
  description = "DynamoDB table storing indexed documents"
  value       = aws_dynamodb_table.documents.name
}

output "processor_lambda_name" {
  description = "PDF processor Lambda name"
  value       = aws_lambda_function.processor.function_name
}

output "indexer_lambda_name" {
  description = "PDF indexer Lambda name"
  value       = aws_lambda_function.indexer.function_name
}

output "next_step" {
  value = "Upload a PDF to s3://${var.existing_bucket_name}/ and watch it get indexed automatically"
}
