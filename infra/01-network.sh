#!/usr/bin/env bash
#
# 01-network.sh — VPC spanning 2 Availability Zones.
#
#   VPC 10.20.0.0/16
#   ├─ AZ a: public 10.20.0.0/24  (ALB, NAT GW)   private 10.20.10.0/24 (EC2)
#   └─ AZ b: public 10.20.1.0/24  (ALB[, NAT GW]) private 10.20.11.0/24 (EC2)
#   Internet Gateway → public route table (0.0.0.0/0 → IGW)
#   NAT Gateway(s)   → private route table per AZ (0.0.0.0/0 → NAT)
#   S3 Gateway endpoint on the private route tables (free; ECR layers come from S3)
#
# Idempotent: IDs are recorded in infra/.state and existing resources are skipped.

set -euo pipefail
# shellcheck source=infra/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
init_script

create_vpc() {
  local vpc_id
  vpc_id="$(state_get VPC_ID)"
  if [[ -n "$vpc_id" ]]; then
    log INFO "VPC exists: ${vpc_id}"
    return
  fi
  log INFO "Creating VPC ${VPC_CIDR}"
  vpc_id="$(aws ec2 create-vpc --cidr-block "$VPC_CIDR" \
    --tag-specifications "$(tag_spec vpc "${PROJECT}-vpc")" \
    --query 'Vpc.VpcId' --output text)"
  aws ec2 wait vpc-available --vpc-ids "$vpc_id"
  aws ec2 modify-vpc-attribute --vpc-id "$vpc_id" --enable-dns-support '{"Value":true}'
  aws ec2 modify-vpc-attribute --vpc-id "$vpc_id" --enable-dns-hostnames '{"Value":true}'
  state_set VPC_ID "$vpc_id"
}

create_igw() {
  local igw_id vpc_id
  vpc_id="$(state_require VPC_ID)"
  igw_id="$(state_get IGW_ID)"
  if [[ -n "$igw_id" ]]; then
    log INFO "Internet Gateway exists: ${igw_id}"
    return
  fi
  log INFO "Creating Internet Gateway"
  igw_id="$(aws ec2 create-internet-gateway \
    --tag-specifications "$(tag_spec internet-gateway "${PROJECT}-igw")" \
    --query 'InternetGateway.InternetGatewayId' --output text)"
  aws ec2 attach-internet-gateway --internet-gateway-id "$igw_id" --vpc-id "$vpc_id"
  state_set IGW_ID "$igw_id"
}

pick_azs() {
  if [[ -n "$(state_get AZ_1)" ]]; then
    return
  fi
  local azs
  azs="$(aws ec2 describe-availability-zones \
    --filters Name=state,Values=available Name=zone-type,Values=availability-zone \
    --query 'sort(AvailabilityZones[].ZoneName)[:2]' --output text)"
  local az1 az2
  read -r az1 az2 <<<"$azs"
  [[ -n "$az1" && -n "$az2" ]] || die "Region ${AWS_REGION} needs at least 2 available AZs"
  state_set AZ_1 "$az1"
  state_set AZ_2 "$az2"
}

# create_subnet KEY CIDR AZ NAME TIER
create_subnet() {
  local key="$1" cidr="$2" az="$3" name="$4" tier="$5" subnet_id vpc_id
  vpc_id="$(state_require VPC_ID)"
  subnet_id="$(state_get "$key")"
  if [[ -n "$subnet_id" ]]; then
    log INFO "Subnet ${name} exists: ${subnet_id}"
    return
  fi
  log INFO "Creating ${tier} subnet ${name} (${cidr}, ${az})"
  subnet_id="$(aws ec2 create-subnet --vpc-id "$vpc_id" --cidr-block "$cidr" \
    --availability-zone "$az" \
    --tag-specifications "ResourceType=subnet,Tags=[{Key=Name,Value=${name}},{Key=Project,Value=${PROJECT}},{Key=Tier,Value=${tier}}]" \
    --query 'Subnet.SubnetId' --output text)"
  # No public IPs are auto-assigned, even in public subnets (only the ALB/NAT live there).
  aws ec2 modify-subnet-attribute --subnet-id "$subnet_id" --no-map-public-ip-on-launch
  state_set "$key" "$subnet_id"
}

create_public_route_table() {
  local rt_id vpc_id igw_id
  vpc_id="$(state_require VPC_ID)"
  igw_id="$(state_require IGW_ID)"
  rt_id="$(state_get PUBLIC_RT_ID)"
  if [[ -z "$rt_id" ]]; then
    log INFO "Creating public route table"
    rt_id="$(aws ec2 create-route-table --vpc-id "$vpc_id" \
      --tag-specifications "$(tag_spec route-table "${PROJECT}-public-rt")" \
      --query 'RouteTable.RouteTableId' --output text)"
    aws ec2 create-route --route-table-id "$rt_id" \
      --destination-cidr-block 0.0.0.0/0 --gateway-id "$igw_id" >/dev/null
    state_set PUBLIC_RT_ID "$rt_id"
  fi
  local subnet
  for subnet in "$(state_require PUBLIC_SUBNET_1)" "$(state_require PUBLIC_SUBNET_2)"; do
    associate_route_table "$rt_id" "$subnet"
  done
}

associate_route_table() {
  local rt_id="$1" subnet_id="$2" existing
  existing="$(aws ec2 describe-route-tables --route-table-ids "$rt_id" \
    --query "RouteTables[0].Associations[?SubnetId=='${subnet_id}'].RouteTableAssociationId" --output text)"
  if [[ -z "$existing" || "$existing" == "None" ]]; then
    aws ec2 associate-route-table --route-table-id "$rt_id" --subnet-id "$subnet_id" >/dev/null
    log INFO "Associated ${subnet_id} with ${rt_id}"
  fi
}

# create_nat INDEX — NAT Gateway (+ Elastic IP) in public subnet INDEX
create_nat() {
  local idx="$1" nat_id alloc_id subnet_id
  nat_id="$(state_get "NAT_GW_${idx}")"
  if [[ -n "$nat_id" ]]; then
    log INFO "NAT Gateway ${idx} exists: ${nat_id}"
    return
  fi
  subnet_id="$(state_require "PUBLIC_SUBNET_${idx}")"
  alloc_id="$(state_get "NAT_EIP_${idx}")"
  if [[ -z "$alloc_id" ]]; then
    alloc_id="$(aws ec2 allocate-address --domain vpc \
      --tag-specifications "$(tag_spec elastic-ip "${PROJECT}-nat-eip-${idx}")" \
      --query 'AllocationId' --output text)"
    state_set "NAT_EIP_${idx}" "$alloc_id"
  fi
  log INFO "Creating NAT Gateway ${idx} in ${subnet_id} (takes 1-3 minutes)"
  nat_id="$(aws ec2 create-nat-gateway --subnet-id "$subnet_id" --allocation-id "$alloc_id" \
    --tag-specifications "$(tag_spec natgateway "${PROJECT}-nat-${idx}")" \
    --query 'NatGateway.NatGatewayId' --output text)"
  state_set "NAT_GW_${idx}" "$nat_id"
  aws ec2 wait nat-gateway-available --nat-gateway-ids "$nat_id"
}

# create_private_route_table INDEX NAT_INDEX
create_private_route_table() {
  local idx="$1" nat_idx="$2" rt_id vpc_id nat_id
  vpc_id="$(state_require VPC_ID)"
  nat_id="$(state_require "NAT_GW_${nat_idx}")"
  rt_id="$(state_get "PRIVATE_RT_${idx}")"
  if [[ -z "$rt_id" ]]; then
    log INFO "Creating private route table ${idx} (default route → ${nat_id})"
    rt_id="$(aws ec2 create-route-table --vpc-id "$vpc_id" \
      --tag-specifications "$(tag_spec route-table "${PROJECT}-private-rt-${idx}")" \
      --query 'RouteTable.RouteTableId' --output text)"
    aws ec2 create-route --route-table-id "$rt_id" \
      --destination-cidr-block 0.0.0.0/0 --nat-gateway-id "$nat_id" >/dev/null
    state_set "PRIVATE_RT_${idx}" "$rt_id"
  fi
  associate_route_table "$rt_id" "$(state_require "PRIVATE_SUBNET_${idx}")"
}

create_s3_endpoint() {
  local ep_id vpc_id
  vpc_id="$(state_require VPC_ID)"
  ep_id="$(state_get S3_ENDPOINT_ID)"
  if [[ -n "$ep_id" ]]; then
    log INFO "S3 gateway endpoint exists: ${ep_id}"
    return
  fi
  log INFO "Creating S3 gateway endpoint for the private route tables"
  ep_id="$(aws ec2 create-vpc-endpoint --vpc-id "$vpc_id" --vpc-endpoint-type Gateway \
    --service-name "com.amazonaws.${AWS_REGION}.s3" \
    --route-table-ids "$(state_require PRIVATE_RT_1)" "$(state_require PRIVATE_RT_2)" \
    --tag-specifications "$(tag_spec vpc-endpoint "${PROJECT}-s3-endpoint")" \
    --query 'VpcEndpoint.VpcEndpointId' --output text)"
  state_set S3_ENDPOINT_ID "$ep_id"
}

main() {
  create_vpc
  create_igw
  pick_azs

  local az1 az2
  az1="$(state_require AZ_1)"
  az2="$(state_require AZ_2)"
  create_subnet PUBLIC_SUBNET_1 "$PUBLIC_SUBNET_CIDR_1" "$az1" "${PROJECT}-public-${az1}" public
  create_subnet PUBLIC_SUBNET_2 "$PUBLIC_SUBNET_CIDR_2" "$az2" "${PROJECT}-public-${az2}" public
  create_subnet PRIVATE_SUBNET_1 "$PRIVATE_SUBNET_CIDR_1" "$az1" "${PROJECT}-private-${az1}" private
  create_subnet PRIVATE_SUBNET_2 "$PRIVATE_SUBNET_CIDR_2" "$az2" "${PROJECT}-private-${az2}" private

  create_public_route_table

  create_nat 1
  if [[ "$NAT_PER_AZ" == true ]]; then
    create_nat 2
    create_private_route_table 1 1
    create_private_route_table 2 2
  else
    create_private_route_table 1 1
    create_private_route_table 2 1
  fi

  create_s3_endpoint
  log INFO "Network ready: VPC $(state_get VPC_ID) across ${az1} + ${az2}"
}

main "$@"
