output "controller_role_arn" { value = aws_iam_role.controller.arn }
output "node_role_arn" { value = aws_iam_role.node.arn }
output "interruption_queue_name" { value = aws_sqs_queue.interruption.name }
output "interruption_queue_arn" { value = aws_sqs_queue.interruption.arn }
