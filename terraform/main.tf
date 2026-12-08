provider "aws" {
  region = "ap-south-1"
}

resource "aws_ecr_repository" "user" {
  name = "user-service"
}
resource "aws_ecr_repository" "product" {
  name = "product-service"
}
resource "aws_ecr_repository" "order" {
  name = "order-service"
}

resource "aws_instance" "app" {
  ami           = "ami-0c55b159cbfafe1f0"
  instance_type = "t2.micro"
  tags = { Name = "microservices-ec2" }
}

resource "aws_security_group" "app_sg" {
  name = "microservices-sg"
  ingress {
    from_port   = 0
    to_port     = 65535
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }
  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }
}
