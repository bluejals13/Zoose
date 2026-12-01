
[profile waf-dev]
region = ap-northeast-2
output = json

[profile waf-prod]
region = ap-northeast-2
role_arn = arn:aws:iam::123456789012:role/TerraformWafDeployRole
source_profile = waf-base