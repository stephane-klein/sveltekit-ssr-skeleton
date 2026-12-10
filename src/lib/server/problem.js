const PROBLEM_TITLES = {
    400: "Bad Request",
    401: "Unauthorized",
    403: "Forbidden",
    404: "Not Found",
    409: "Conflict",
    413: "Payload Too Large",
    422: "Unprocessable Entity",
};

export function problem(status, detail, instance) {
    return new Response(
        JSON.stringify({
            type: "about:blank",
            title: PROBLEM_TITLES[status] || "Error",
            status,
            detail,
            instance,
        }),
        {
            status,
            headers: { "content-type": "application/problem+json" },
        },
    );
}
