output "instance_id" {
  value = aws_instance.mongodb.id
}

output "private_ip" {
  value = aws_instance.mongodb.private_ip
}

output "public_ip" {
  value = aws_instance.mongodb.public_ip
}

output "ami_id" {
  value = aws_instance.mongodb.ami
}

output "ami_name" {
  value = data.aws_ami.ubuntu_focal.name
}

output "security_group_id" {
  value = aws_security_group.mongodb.id
}

output "role_name" {
  value = aws_iam_role.mongodb.name
}

output "role_arn" {
  value = aws_iam_role.mongodb.arn
}
