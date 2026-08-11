FROM nginx:alpine

# Force Docker layer cache busting for dynamic Date.now() timestamp script loader
ARG BUILD_DATE=2026-08-11_11:35:00
LABEL build_date="${BUILD_DATE}"

COPY build/web /usr/share/nginx/html
COPY nginx.conf /etc/nginx/conf.d/default.conf

EXPOSE 80

CMD ["nginx", "-g", "daemon off;"]
