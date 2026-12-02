package com.cloudlab.inventory;

import java.util.List;
import java.util.Map;
import org.springframework.boot.SpringApplication;
import org.springframework.boot.autoconfigure.SpringBootApplication;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.RestController;

/**
 * Stateless Spring Boot microservice for inventory status, health probes, and sample catalog items.
 */
@SpringBootApplication
@RestController
public class InventoryApplication {

    private static final List<Map<String, Object>> SAMPLE_ITEMS = List.of(
        Map.of("sku", "SKU-101", "name", "Cloud Server Rack", "stock", 12),
        Map.of("sku", "SKU-102", "name", "NVMe Storage Node", "stock", 34)
    );

    public static void main(String[] args) {
        SpringApplication.run(InventoryApplication.class, args);
    }

    @GetMapping("/api/v1/status")
    public Map<String, String> getStatus() {
        String version = System.getenv().getOrDefault("APP_VERSION", "1.0.0-local");
        return Map.of(
            "service", "inventory-service",
            "status", "OPERATIONAL",
            "version", version
        );
    }

    @GetMapping("/healthz")
    public Map<String, String> healthz() {
        return Map.of("probe", "READY");
    }

    @GetMapping("/api/v1/items")
    public List<Map<String, Object>> getItems() {
        return SAMPLE_ITEMS;
    }
}
