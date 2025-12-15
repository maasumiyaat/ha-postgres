#!/bin/bash
# test_cluster.sh

echo "=== PostgreSQL HA Cluster Test ==="

DB1_IP="10.116.238.92"
DB2_IP="10.116.238.25"
DB3_IP="10.116.238.228"

# Test etcd cluster
echo "=== Testing etcd cluster ==="
for ip in "$DB1_IP" "$DB2_IP" "$DB3_IP"; do
    echo "Testing etcd on $ip..."
    if ssh root@"$ip" "/usr/local/bin/etcdctl --endpoints=http://localhost:2379 endpoint health" 2>/dev/null; then
        echo "  ✓ etcd healthy"
    else
        echo "  ✗ etcd unhealthy"
    fi
done

# Test Patroni cluster
echo "=== Testing Patroni cluster ==="
echo "Cluster status:"
ssh postgres@"$DB1_IP" "patronictl -c /etc/patroni/patroni.yml list" 2>/dev/null || echo "Failed to get cluster status"

# Find master
master_ip=""
for ip in "$DB1_IP" "$DB2_IP" "$DB3_IP"; do
    role=$(PGPASSWORD=postgres psql -h "$ip" -U postgres -d postgres -t -c "SELECT CASE WHEN pg_is_in_recovery() THEN 'replica' ELSE 'master' END;" 2>/dev/null | tr -d '[:space:]')
    if [ "$role" = "master" ]; then
        master_ip="$ip"
        echo "Master found: $ip"
        break
    fi
done

if [ -z "$master_ip" ]; then
    echo "ERROR: No master found!"
    exit 1
fi

# Test replication
echo "=== Testing replication ==="
echo "Creating test data on master..."
PGPASSWORD=postgres psql -h "$master_ip" -U postgres -d postgres -c "
    DROP TABLE IF EXISTS cluster_test;
    CREATE TABLE cluster_test (id int, data text, created_at timestamp default now());
    INSERT INTO cluster_test (id, data) VALUES (1, 'Test data from master');
" >/dev/null 2>&1

sleep 3

echo "Checking replication on all nodes..."
for ip in "$DB1_IP" "$DB2_IP" "$DB3_IP"; do
    count=$(PGPASSWORD=postgres psql -h "$ip" -U postgres -d postgres -t -c "SELECT COUNT(*) FROM cluster_test;" 2>/dev/null | tr -d '[:space:]')
    if [ "$count" = "1" ]; then
        echo "  ✓ $ip: Replication working"
    else
        echo "  ✗ $ip: Replication failed"
    fi
done

# Test ProxySQL
echo "=== Testing ProxySQL ==="
if PGPASSWORD=postgres psql -h "$DB1_IP" -p 6033 -U postgres -d postgres -c "SELECT 'ProxySQL connection successful';" >/dev/null 2>&1; then
    echo "✓ ProxySQL connection successful"
else
    echo "✗ ProxySQL connection failed"
fi

echo "=== Test completed ==="