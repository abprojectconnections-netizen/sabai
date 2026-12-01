package main

import (
	"context"
	"flag"
	"log"
	"net"
	"net/http"
	"os"
	"os/signal"
	"syscall"
	"time"

	"github.com/gin-gonic/gin"
	"github.com/travel-super-app/backend/internal/platform/database"
	"github.com/travel-super-app/backend/internal/platform/httpapi"
	"github.com/travel-super-app/backend/internal/platform/metrics"
	"github.com/travel-super-app/backend/internal/platform/server"
)

func main() {
	healthcheck := flag.Bool("healthcheck", false, "probe http://127.0.0.1:$APP_PORT/ready once and exit 0 (ready) or 1 (for container health checks)")
	flag.Parse()
	port := os.Getenv("APP_PORT")
	if port == "" {
		port = "8080"
	}
	if *healthcheck {
		if err := server.Probe("http://127.0.0.1:"+port+"/ready", 3*time.Second); err != nil {
			log.Printf("healthcheck: %v", err)
			os.Exit(1)
		}
		return
	}

	router := gin.New()
	router.Use(gin.Logger(), gin.Recovery(), httpapi.Metrics(metrics.Default), httpapi.CORS(os.Getenv("CORS_ALLOWED_ORIGINS")), httpapi.SecurityHeaders(), httpapi.RequestID())
	dsn := os.Getenv("MYSQL_DSN")
	if dsn == "" {
		log.Fatal("MYSQL_DSN is required")
	}
	db, err := database.Open(dsn)
	if err != nil {
		log.Fatalf("connect to MySQL: %v", err)
	}
	defer db.Close()
	httpapi.RegisterRoutes(router, db, os.Getenv("JWT_SECRET"))

	ln, err := net.Listen("tcp", ":"+port)
	if err != nil {
		log.Fatalf("listen on :%s: %v", port, err)
	}
	// SIGTERM (docker stop, Kubernetes) and Ctrl-C stop accepting new connections and let in-flight requests finish.
	ctx, stop := signal.NotifyContext(context.Background(), syscall.SIGINT, syscall.SIGTERM)
	defer stop()
	// Metrics on their OWN listener (METRICS_ADDR, e.g. 127.0.0.1:9090 or :9090 inside a private network), never on the
	// public port. Unset = no metrics endpoint.
	metricsDone := make(chan error, 1)
	if addr := os.Getenv("METRICS_ADDR"); addr != "" {
		mln, err := net.Listen("tcp", addr)
		if err != nil {
			log.Fatalf("metrics listen on %s: %v", addr, err)
		}
		mux := http.NewServeMux()
		mux.Handle("/metrics", metrics.Default.Handler())
		go func() { metricsDone <- server.Serve(ctx, server.New("", mux), mln, 5*time.Second) }()
		log.Printf("metrics on %s/metrics", addr)
	} else {
		metricsDone <- nil
	}
	log.Printf("Travel Super App API listening on :%s", port)
	if err := server.Serve(ctx, server.New("", router), ln, server.ShutdownTimeout); err != nil {
		log.Fatalf("server: %v", err)
	}
	stop() // the API stopped for another reason than a signal: stop the metrics listener too
	if err := <-metricsDone; err != nil {
		log.Printf("metrics server: %v", err)
	}
	log.Print("API stopped cleanly")
}
