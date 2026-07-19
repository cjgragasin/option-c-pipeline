# Option C — Event-Driven PDF Processing Pipeline

Enhancement for the GenAI QnA Bot. Auto-indexes PDFs on upload so questions are answered faster without re-reading the full PDF every time.

## Architecture

```
PDF uploaded to S3
    │  (automatic trigger)
    ▼
Lambda: pdf-processor
    │  reads PDF, calls Gemini to extract content
    ▼
SQS Queue (buffers job)
    │
    ▼
Lambda: pdf-indexer
    │  stores extracted content in DynamoDB
    ▼
DynamoDB: genai-documents

(when user asks a question)
    ▼
genai-qna-bot (updated)
    ├── checks DynamoDB first (fast path)
    └── falls back to S3 PDF if not indexed yet
```

## Before You Deploy

### Step 1 — Get your existing Lambda's IAM role name
```powershell
aws lambda get-function-configuration --function-name genai-qna-bot --query "Role" --output text
```
Copy the role name (last part after `/`) and paste into `terraform.tfvars` as `existing_lambda_role_name`

### Step 2 — Fill in terraform.tfvars
```hcl
existing_lambda_role_name = "your-role-name-here"
gemini_api_key            = "your-gemini-api-key"
```

## Deploy

```powershell
terraform init
terraform plan
terraform apply
```

## After Deploying

### Step 1 — Update your genai-qna-bot code
Replace your Lambda code with `lambda_updated_qna/handler.py`
Add environment variable to genai-qna-bot:
- Key: `DOCUMENTS_TABLE`
- Value: `genai-documents`

### Step 2 — Test the pipeline
Upload a PDF to your S3 bucket and watch it auto-index:
```powershell
aws s3 cp your-file.pdf s3://cjgragasin.ai.project/
```

Check DynamoDB after ~30 seconds:
```powershell
aws dynamodb scan --table-name genai-documents
```

### Step 3 — Ask a question
Your existing frontend works as before — but now answers come from the index instead of re-reading the PDF.

## Destroy

```powershell
terraform destroy
```
Note: This only destroys the new resources. Your existing S3 bucket, genai-qna-bot Lambda, and API Gateway are untouched.
