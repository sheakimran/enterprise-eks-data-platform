output "role_arn" { value = aws_iam_role.this.arn }
output "security_group_id" { value = aws_security_group.this.id }
output "eks_instance_id" { value = aws_instance.eks.id }
output "db_instance_id" { value = aws_instance.db.id }
output "eks_instance_public_ip" { value = aws_instance.eks.public_ip }
output "db_instance_public_ip" { value = aws_instance.db.public_ip }
