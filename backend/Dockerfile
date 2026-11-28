FROM golang:1.23-alpine AS build
WORKDIR /src
COPY go.mod go.sum* ./
RUN go mod download
COPY . .
RUN CGO_ENABLED=0 GOOS=linux go build -trimpath -ldflags="-s -w" -o /out/travel-api ./cmd/api \
 && CGO_ENABLED=0 GOOS=linux go build -trimpath -ldflags="-s -w" -o /out/travel-worker ./cmd/worker

FROM gcr.io/distroless/static-debian12
COPY --from=build /out/travel-api /travel-api
# Same image runs the scheduled jobs: docker-compose starts it with entrypoint /travel-worker.
COPY --from=build /out/travel-worker /travel-worker
EXPOSE 8080
USER nonroot:nonroot
ENTRYPOINT ["/travel-api"]
