variable "region" {
  description = "AWS region"
  type        = string
  default     = "ap-southeast-1"
}

variable "project_name" {
  description = "Prefix for all new resource names"
  type        = string
  default     = "genai-pipeline"
}

variable "existing_bucket_name" {
  description = "Your existing S3 bucket that stores PDFs"
  type        = string
  default     = "cjgragasin.ai.project"
}

variable "existing_lambda_name" {
  description = "Your existing QnA bot Lambda function name"
  type        = string
  default     = "genai-qna-bot"
}

variable "existing_lambda_role_name" {
  description = "IAM role name attached to your existing genai-qna-bot Lambda"
  type        = string
  # You will fill this in terraform.tfvars after running:
  # aws lambda get-function-configuration --function-name genai-qna-bot --query "Role"
}

variable "gemini_api_key" {
  description = "Your Gemini API key"
  type        = string
  sensitive   = true
}
