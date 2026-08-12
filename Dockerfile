FROM nginx:alpine

# Force Docker layer cache busting for hybrid SSE & polling pairing engine
ARG BUILD_DATE=2026-08-12_19:25:00
LABEL build_date="${BUILD_DATE}"

COPY build/web /usr/share/nginx/html
COPY nginx.conf /etc/nginx/conf.d/default.conf

EXPOSE 80

CMD ["nginx", "-g", "daemon off;"]
