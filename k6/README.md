
---
**To begin with, you must have k6 installed**

---
run `docker compose up --build` to start the services
> Wait for the services to be up
```text
nginx-1     | /docker-entrypoint.sh: Configuration complete; ready for start up
```

### k6/

- install deps:
```bash
cd k6
npm install
```
- Run the load test script
```bash
k6 run main.ts
```

![Alt text](pics/4aa75acc-7a18-4f89-b602-2990eeb21250.jpg)


- Observe from the other terminal the traffic reported by nginx gradually growing as more virtual users are instntiated

![Alt text](pics/dd84836c-be47-4df5-b6b8-ceb227f3b00f.jpg)

- At the end view the metrics

![Alt text](pics/310a8687-ff3a-4ef3-8552-3286efbf5c5a.jpg)
![Alt text](pics/a528d768-cfd7-483c-80f3-5f4d23ab3cc7.jpg)
